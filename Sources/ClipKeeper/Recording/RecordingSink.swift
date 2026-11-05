import AVFoundation
import ClipKeeperCore
import OSLog
import ScreenCaptureKit

/// Nhận mẫu từ `SCStream` và ghi vào file `.mov` qua `AVAssetWriter`: một track H.264 (HEVC khi quá lớn
/// cho H.264) và một track AAC cho mỗi nguồn âm đang bật (âm thanh hệ thống, micro) — `VideoExporter` trộn sau.
///
/// `@unchecked Sendable`: mọi trạng thái thay đổi được (writer sau khi khởi tạo, đồng hồ, mốc thời gian) chỉ được
/// chạm trên `queue` — SCStream giao mẫu trên `queue`, còn pause/resume/finish/discard từ main đều `queue.async` vào.
/// `init` chạy trên main trước khi mẫu nào tới (luồng chưa bắt đầu), nên không tranh chấp. Thuộc tính `let` bất biến.
@available(macOS 15.0, *)
final class RecordingSink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.clipkeeper.screen-recorder", qos: .userInitiated)

    /// H.264 tối đa 4096 px mỗi cạnh và 4096×2304 px mỗi khung (level 5.2) — lớn hơn thì ghi HEVC.
    private static let maxH264Side = 4096
    private static let maxH264Pixels = 4096 * 2304
    /// Bit/pixel/khung cho bản thô (sẽ được xuất lại) — đủ nét cho chữ trên màn hình.
    private static let bitsPerPixel = 0.12
    private static let keyFrameSeconds = 2
    private static let audioSampleRate = 48_000
    private static let audioBitRatePerChannel = 64_000
    /// Mẫu âm thanh chồng lên mẫu trước quá ngưỡng này (do đua giữa tạm dừng và mẫu đang tới) bị bỏ.
    private static let audioOverlapTolerance = CMTime(value: 1, timescale: 1_000)
    /// Độ phân giải khi đổi số giây tạm dừng (Double) sang CMTime.
    private static let pauseTimescale: CMTimeScale = 1_000_000

    private let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInputs: [SCStreamOutputType: AVAssetWriterInput]
    private let onStop: @Sendable (Error) -> Void
    private let logger = Logger(subsystem: "com.clipkeeper", category: "recording")

    // Chỉ chạm trên `queue`.
    private var clock: RecordingClock
    /// Khung hình đầu đã ghi được: giờ host (giây) và mốc đã trừ tạm dừng — mốc 0 của file.
    private var origin: (seconds: Double, time: CMTime)?
    private var isSessionStarted = false
    /// Khung cuối (mẫu gốc + mốc trong file) — ghi lại ở mốc dừng để khung đứng yên cuối không bị cụt.
    private var lastVideo: (sample: CMSampleBuffer, time: CMTime)?
    /// Khung hoàn chỉnh mới nhất tới trong lúc dừng — ghi ở mốc tiếp tục, vì SCStream chỉ giao khung khi
    /// màn hình đổi: không có nó, cảnh đã đổi trong lúc dừng chỉ hiện khi có gì đó chuyển động tiếp.
    private var pausedFrame: CMSampleBuffer?
    private var audioEnds: [SCStreamOutputType: CMTime] = [:]
    private var isFinished = false
    private var hasReportedFailure = false

    /// `audioSources`: `.audio` (âm thanh hệ thống) và/hoặc `.microphone`. `clock`: các lần dừng đã có trước khi
    /// tạo sink (người dùng bấm dừng lúc đang khởi động). `onStop` được gọi (ngoài main) khi luồng tự dừng vì lỗi
    /// hoặc writer hỏng — tối đa một lần cho lỗi writer.
    init(url: URL, width: Int, height: Int, fps: Int, audioSources: [SCStreamOutputType], clock: RecordingClock,
         onStop: @escaping @Sendable (Error) -> Void) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoSettings = Self.videoSettings(width: width, height: height, fps: fps)
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw ScreenRecorderError.cannotCreateWriter
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else { throw ScreenRecorderError.cannotCreateWriter }
        writer.add(videoInput)

        var audioInputs: [SCStreamOutputType: AVAssetWriterInput] = [:]
        for source in audioSources {
            let settings = Self.audioSettings(channels: source == .microphone ? 1 : 2)
            guard writer.canApply(outputSettings: settings, forMediaType: .audio) else {
                throw ScreenRecorderError.cannotCreateWriter
            }
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw ScreenRecorderError.cannotCreateWriter }
            writer.add(input)
            audioInputs[source] = input
        }

        // Bắt đầu ghi ngay để lỗi (file đã tồn tại, cấu hình hỏng) lộ ra ở `start()`;
        // phiên (`startSession`) chỉ mở ở khung hình hoàn chỉnh đầu tiên.
        guard writer.startWriting() else {
            throw writer.error ?? ScreenRecorderError.cannotCreateWriter
        }
        self.url = url
        self.writer = writer
        self.videoInput = videoInput
        self.audioInputs = audioInputs
        self.clock = clock
        self.onStop = onStop
        super.init()
    }

    // MARK: - Từ main (đều nhảy vào queue)

    func pause(at time: Double) {
        queue.async { self.clock.pause(at: time) }
    }

    func resume(at time: Double) {
        queue.async {
            self.clock.resume(at: time)
            self.appendPausedFrame(resumedAt: time)
        }
    }

    /// Chốt file ở `stopTime` (giờ host, giây). Chưa có khung nào → xoá file và ném `noFrames`.
    func finish(at stopTime: Double) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { self.finishOnQueue(at: stopTime) { continuation.resume(with: $0) } }
        }
    }

    /// Bỏ bản ghi: huỷ writer và xoá file.
    func discard() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.discardOnQueue()
                continuation.resume()
            }
        }
    }

    // MARK: - SCStreamOutput / SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isFinished, writer.status == .writing, sampleBuffer.isValid else {
            reportFailureIfNeeded()
            return
        }
        switch type {
        case .screen: appendVideo(sampleBuffer)
        case .audio, .microphone: appendAudio(sampleBuffer, from: type)
        @unknown default: return
        }
        reportFailureIfNeeded()
    }

    /// Gọi trên queue riêng của ScreenCaptureKit — chỉ chạm `onStop` (bất biến).
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStop(error)
    }

    // MARK: - Ghi mẫu (trên queue)

    private func appendVideo(_ sample: CMSampleBuffer) {
        guard Self.isComplete(sample) else { return }
        let pts = sample.presentationTimeStamp
        guard clock.adjusted(pts.seconds) != nil else {
            // Đang dừng: giữ khung mới nhất cho lúc tiếp tục. Khung trễ thuộc khoảng dừng đã qua thì bỏ.
            if clock.isPaused { pausedFrame = sample }
            return
        }
        appendFrame(sample, at: pts)
    }

    private func appendPausedFrame(resumedAt time: Double) {
        guard let frame = pausedFrame else { return }
        pausedFrame = nil
        guard !isFinished, writer.status == .writing else { return }
        appendFrame(frame, at: CMTime(seconds: time, preferredTimescale: Self.pauseTimescale))
        reportFailureIfNeeded()
    }

    /// Ghi `sample` như thể được chụp ở `pts` (giờ host). Khung đầu ghi được trở thành mốc 0 của file.
    private func appendFrame(_ sample: CMSampleBuffer, at pts: CMTime) {
        guard videoInput.isReadyForMoreMediaData, let unpaused = unpausedTime(of: pts) else { return }
        let time = unpaused - (origin?.time ?? unpaused)
        // Mốc phải tăng ngặt; khung tới trước khi lệnh tạm dừng kịp vào queue có thể vượt mốc sau khi tiếp tục.
        if let last = lastVideo, time <= last.time { return }
        guard let copy = shifted(sample, by: sample.presentationTimeStamp - time) else { return }
        if !isSessionStarted {
            writer.startSession(atSourceTime: .zero)
            isSessionStarted = true
        }
        guard videoInput.append(copy) else { return }
        if origin == nil { origin = (pts.seconds, unpaused) }
        lastVideo = (sample, time)
    }

    private func appendAudio(_ sample: CMSampleBuffer, from source: SCStreamOutputType) {
        // Chưa có khung hình đầu → chưa có phiên: tiếng trước đó bị bỏ.
        guard let origin, let input = audioInputs[source], input.isReadyForMoreMediaData else { return }
        let pts = sample.presentationTimeStamp
        guard let unpaused = unpausedTime(of: pts) else { return }
        let time = unpaused - origin.time
        // Nằm hẳn trước khung đầu → bỏ; vắt qua mốc 0 thì vẫn ghi, phiên (mở ở 0) tự cắt phần trước.
        let duration = sample.duration.isValid ? sample.duration : .zero
        guard time >= .zero || time + duration > .zero else { return }
        guard let trimmed = trimmingOverlap(of: sample, at: time, previousEnd: audioEnds[source]),
              let copy = shifted(trimmed, by: pts - time) else { return }
        if input.append(copy) {
            let start = copy.presentationTimeStamp
            audioEnds[source] = copy.duration.isValid ? start + copy.duration : start
        }
    }

    /// Mẫu đầu sau khi tiếp tục thường chồng lên đuôi mẫu cuối trước lúc dừng (mẫu đó kéo quá mốc dừng):
    /// cắt bỏ phần chồng thay vì bỏ cả mẫu. Chồng ≤ `audioOverlapTolerance` (sai số làm tròn) thì giữ nguyên.
    /// nil khi cả mẫu nằm trong phần đã ghi hoặc không cắt được.
    private func trimmingOverlap(of sample: CMSampleBuffer, at time: CMTime, previousEnd: CMTime?) -> CMSampleBuffer? {
        guard let previousEnd, time + Self.audioOverlapTolerance < previousEnd else { return sample }
        guard let trimmed = sample.droppingLeadingAudio(previousEnd - time) else {
            logger.debug("Bỏ một mẫu âm thanh chồng lên mẫu trước")
            return nil
        }
        return trimmed
    }

    /// PTS sau khi trừ các khoảng tạm dừng trước nó (qua `RecordingClock.adjusted`); nil nếu rơi vào lúc dừng.
    /// Chỉ phần đã trừ đổi sang CMTime để mốc gốc giữ nguyên độ chính xác — các mẫu liền nhau vẫn liền nhau.
    private func unpausedTime(of pts: CMTime) -> CMTime? {
        let seconds = pts.seconds
        guard let adjusted = clock.adjusted(seconds) else { return nil }
        let removed = seconds - adjusted
        guard removed > 0 else { return pts }
        return pts - CMTime(value: CMTimeValue((removed * Double(Self.pauseTimescale)).rounded()),
                            timescale: Self.pauseTimescale)
    }

    /// Bản sao của `sample` với mọi mốc PTS/DTS lùi đi `offset`.
    private func shifted(_ sample: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        do {
            let timings = try sample.sampleTimingInfos().map { info in
                CMSampleTimingInfo(
                    duration: info.duration,
                    presentationTimeStamp: info.presentationTimeStamp - offset,
                    decodeTimeStamp: info.decodeTimeStamp.isValid ? info.decodeTimeStamp - offset : .invalid)
            }
            return try CMSampleBuffer(copying: sample, withNewTiming: timings)
        } catch {
            logger.debug("Bỏ một mẫu không đổi được mốc thời gian: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Chỉ khung `.complete` mang ảnh mới; `.idle`/`.blank`/… không có (hoặc không đổi) nội dung.
    private static func isComplete(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    private func reportFailureIfNeeded() {
        guard writer.status == .failed, !hasReportedFailure, !isFinished else { return }
        hasReportedFailure = true
        onStop(writer.error ?? ScreenRecorderError.writerFailed(nil))
    }

    // MARK: - Chốt / huỷ (trên queue)

    private func finishOnQueue(at stopTime: Double, completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        guard !isFinished else {
            completion(.failure(ScreenRecorderError.cancelled))
            return
        }
        isFinished = true
        pausedFrame = nil // cảnh trong lúc dừng không vào file
        guard let origin else {
            discardOnQueue()
            completion(.failure(ScreenRecorderError.noFrames))
            return
        }
        guard writer.status == .writing else {
            let error = writer.error ?? ScreenRecorderError.writerFailed(nil)
            discardOnQueue()
            completion(.failure(error))
            return
        }
        let stopped = CMTime(seconds: clock.elapsed(from: origin.seconds, to: stopTime),
                             preferredTimescale: Self.pauseTimescale)
        let end = max(stopped, lastVideo?.time ?? .zero)
        holdLastFrame(until: end)
        // Tiếng lố quá `end` (mẫu tới sau lúc bấm dừng) bị cắt bởi endSession.
        writer.endSession(atSourceTime: end)
        videoInput.markAsFinished()
        audioInputs.values.forEach { $0.markAsFinished() }
        writer.finishWriting {
            self.queue.async { completion(self.completedResult()) }
        }
    }

    /// Ghi lại khung cuối ở mốc dừng: SCStream chỉ giao khung khi màn hình đổi, nên nếu không thì
    /// track hình kết thúc ở khung cuối cùng thay vì lúc bấm dừng.
    private func holdLastFrame(until end: CMTime) {
        defer { lastVideo = nil } // trả surface về pool của SCStream
        guard let last = lastVideo, end > last.time, videoInput.isReadyForMoreMediaData,
              let copy = shifted(last.sample, by: last.sample.presentationTimeStamp - end) else { return }
        if !videoInput.append(copy) {
            logger.error("Không ghi được khung cuối: \(self.writer.error?.localizedDescription ?? "?", privacy: .public)")
        }
    }

    private func completedResult() -> Result<URL, Error> {
        guard writer.status == .completed else {
            let error = writer.error ?? ScreenRecorderError.writerFailed(nil)
            removeFile()
            return .failure(error)
        }
        return .success(url)
    }

    private func discardOnQueue() {
        isFinished = true
        lastVideo = nil
        pausedFrame = nil
        if writer.status == .writing { writer.cancelWriting() }
        removeFile()
    }

    private func removeFile() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            logger.error("Không xoá được bản quay: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Cấu hình

    private static func videoSettings(width: Int, height: Int, fps: Int) -> [String: Any] {
        let fitsH264 = max(width, height) <= maxH264Side && width * height <= maxH264Pixels
        let bitRate = Int(Double(width * height * fps) * bitsPerPixel)
        return [
            AVVideoCodecKey: fitsH264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * keyFrameSeconds,
            ] as [String: Any],
        ]
    }

    /// AAC 48 kHz; AVAssetWriter tự đổi định dạng PCM nguồn (số kênh, tần số) sang cấu hình này.
    private static func audioSettings(channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: audioSampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: audioBitRatePerChannel * channels,
        ]
    }
}
