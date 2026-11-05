import AVFoundation
import Foundation
import OSLog

/// Lỗi của bộ quay màn hình (`ScreenRecorder`) và bộ ghi (`RecordingWriter`).
public enum ScreenRecorderError: LocalizedError {
    case alreadyStarted
    case emptyRegion
    case noFrames
    case cannotCreateWriter
    case writerFailed(String?)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .alreadyStarted: "Bản quay này đã được bắt đầu."
        case .emptyRegion: "Vùng quay trống."
        case .noFrames: "Chưa quay được khung hình nào."
        case .cannotCreateWriter: "Không thể tạo file quay."
        case .writerFailed(let reason): "Ghi file quay thất bại\(reason.map { ": \($0)" } ?? ".")"
        case .cancelled: "Đã huỷ bản quay."
        }
    }
}

/// Nguồn âm thanh khi quay — mỗi nguồn một track AAC riêng.
public enum RecordingAudioSource: Hashable, Sendable {
    case system
    case microphone
}

/// Ghi mẫu hình/tiếng (mốc giờ host) vào file `.mov` qua `AVAssetWriter`: một track H.264 (HEVC khi quá lớn
/// cho H.264) và một track AAC cho mỗi nguồn âm — `VideoExporter` trộn sau. Tạm dừng liền mạch: mẫu trong lúc
/// dừng bị bỏ, mẫu sau đó lùi mốc theo `RecordingClock`; file bắt đầu ở 0 tại khung hình đầu tiên.
///
/// `@unchecked Sendable`: mọi trạng thái thay đổi được (writer sau khi khởi tạo, đồng hồ, mốc thời gian) chỉ được
/// chạm trên `queue` — `appendVideo`/`appendAudio` phải được gọi trên `queue` (nguồn mẫu dùng nó làm hàng đợi giao
/// mẫu), còn `pause`/`resume`/`finish`/`discard` gọi từ đâu cũng được vì đều `queue.async` vào.
/// `init` chạy trước khi có mẫu nào, nên không tranh chấp. Thuộc tính `let` bất biến.
public final class RecordingWriter: @unchecked Sendable {
    public let queue = DispatchQueue(label: "com.clipkeeper.screen-recorder", qos: .userInitiated)

    /// H.264 tối đa 4096 px mỗi cạnh và 4096×2304 px mỗi khung (level 5.2) — lớn hơn thì ghi HEVC.
    private static let maxH264Side = 4096
    private static let maxH264Pixels = 4096 * 2304
    /// Bit/pixel/khung cho bản thô (sẽ được xuất lại) — đủ nét cho chữ trên màn hình.
    private static let bitsPerPixel = 0.12
    private static let keyFrameSeconds = 2
    private static let audioSampleRate = 48_000
    private static let audioBitRatePerChannel = 64_000
    /// Mẫu âm thanh chồng lên mẫu trước quá ngưỡng này (do đua giữa tạm dừng và mẫu đang tới) bị cắt phần chồng.
    private static let audioOverlapTolerance = CMTime(value: 1, timescale: 1_000)
    /// Độ phân giải khi đổi số giây (Double) sang CMTime.
    private static let secondsTimescale: CMTimeScale = 1_000_000_000

    private let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInputs: [RecordingAudioSource: AVAssetWriterInput]
    private let onFailure: @Sendable (Error) -> Void
    private let logger = Logger(subsystem: "com.clipkeeper", category: "recording")

    // Chỉ chạm trên `queue`.
    private var clock: RecordingClock
    /// Khung hình đầu đã ghi được: giờ host (giây) và mốc đã trừ tạm dừng — mốc 0 của file.
    private var origin: (seconds: Double, time: CMTime)?
    private var isSessionStarted = false
    /// Khung cuối (mẫu gốc + mốc trong file) — ghi lại ở mốc dừng để khung đứng yên cuối không bị cụt.
    private var lastVideo: (sample: CMSampleBuffer, time: CMTime)?
    /// Khung mới nhất tới trong lúc dừng — ghi ở mốc tiếp tục, vì nguồn (SCStream) chỉ giao khung khi màn hình
    /// đổi: không có nó, cảnh đã đổi trong lúc dừng chỉ hiện khi có gì đó chuyển động tiếp.
    private var pausedFrame: CMSampleBuffer?
    private var audioEnds: [RecordingAudioSource: CMTime] = [:]
    private var isFinished = false
    private var hasReportedFailure = false

    /// `clock`: các lần dừng đã có trước khi tạo bộ ghi (người dùng bấm dừng lúc đang khởi động).
    /// `onFailure` được gọi (trên `queue`) tối đa một lần khi writer hỏng giữa chừng.
    public init(url: URL, width: Int, height: Int, fps: Int, audioSources: [RecordingAudioSource],
                clock: RecordingClock = RecordingClock(), onFailure: @escaping @Sendable (Error) -> Void) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoSettings = Self.videoSettings(width: width, height: height, fps: fps)
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw ScreenRecorderError.cannotCreateWriter
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else { throw ScreenRecorderError.cannotCreateWriter }
        writer.add(videoInput)

        var audioInputs: [RecordingAudioSource: AVAssetWriterInput] = [:]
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

        // Bắt đầu ghi ngay để lỗi (file đã tồn tại, cấu hình hỏng) lộ ra khi khởi tạo;
        // phiên (`startSession`) chỉ mở ở khung hình đầu tiên.
        guard writer.startWriting() else {
            throw writer.error ?? ScreenRecorderError.cannotCreateWriter
        }
        self.url = url
        self.writer = writer
        self.videoInput = videoInput
        self.audioInputs = audioInputs
        self.clock = clock
        self.onFailure = onFailure
    }

    // MARK: - Điều khiển (gọi từ đâu cũng được)

    /// `time`: giờ host (giây), cùng nguồn giờ với PTS của mẫu.
    public func pause(at time: Double) {
        queue.async { self.clock.pause(at: time) }
    }

    public func resume(at time: Double) {
        queue.async {
            self.clock.resume(at: time)
            self.appendPausedFrame(resumedAt: time)
        }
    }

    /// Chốt file ở `stopTime` (giờ host, giây). Chưa có khung nào → xoá file và ném `noFrames`.
    public func finish(at stopTime: Double) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { self.finishOnQueue(at: stopTime) { continuation.resume(with: $0) } }
        }
    }

    /// Bỏ bản ghi: huỷ writer và xoá file.
    public func discard() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.discardOnQueue()
                continuation.resume()
            }
        }
    }

    // MARK: - Mẫu (gọi trên `queue`)

    /// Một khung hình hoàn chỉnh (nguồn đã lọc khung không có ảnh mới).
    public func appendVideo(_ sample: CMSampleBuffer) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard isAccepting(sample) else { return }
        let pts = sample.presentationTimeStamp
        if clock.adjusted(pts.seconds) != nil {
            appendFrame(sample, at: pts)
        } else if clock.isPaused {
            // Đang dừng: giữ khung mới nhất cho lúc tiếp tục. Khung trễ thuộc khoảng dừng đã qua thì bỏ.
            pausedFrame = sample
        }
        reportFailureIfNeeded()
    }

    public func appendAudio(_ sample: CMSampleBuffer, from source: RecordingAudioSource) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard isAccepting(sample) else { return }
        appendAudioSample(sample, from: source)
        reportFailureIfNeeded()
    }

    // MARK: - Ghi (trên queue)

    private func isAccepting(_ sample: CMSampleBuffer) -> Bool {
        guard !isFinished, writer.status == .writing, sample.isValid else {
            reportFailureIfNeeded()
            return false
        }
        return true
    }

    private func appendPausedFrame(resumedAt time: Double) {
        guard let frame = pausedFrame else { return }
        pausedFrame = nil
        guard !isFinished, writer.status == .writing else { return }
        // Đưa đúng `time` (Double) vào đồng hồ: CMTime làm tròn có thể rơi ngay trước mốc tiếp tục → bị coi là đang dừng.
        appendFrame(frame, at: CMTime(seconds: time, preferredTimescale: Self.secondsTimescale), hostSeconds: time)
        reportFailureIfNeeded()
    }

    /// Ghi `sample` như thể được chụp ở `pts` (giờ host). Khung đầu ghi được trở thành mốc 0 của file.
    private func appendFrame(_ sample: CMSampleBuffer, at pts: CMTime, hostSeconds: Double? = nil) {
        guard videoInput.isReadyForMoreMediaData,
              let unpaused = unpausedTime(of: pts, seconds: hostSeconds ?? pts.seconds) else { return }
        let time = unpaused - (origin?.time ?? unpaused)
        // Mốc phải tăng ngặt; khung tới trước khi lệnh tạm dừng kịp vào queue có thể vượt mốc sau khi tiếp tục.
        if let last = lastVideo, time <= last.time { return }
        guard let copy = retimed(sample, to: time) else { return }
        if !isSessionStarted {
            writer.startSession(atSourceTime: .zero)
            isSessionStarted = true
        }
        guard videoInput.append(copy) else { return }
        if origin == nil { origin = (hostSeconds ?? pts.seconds, unpaused) }
        lastVideo = (sample, time)
    }

    private func appendAudioSample(_ sample: CMSampleBuffer, from source: RecordingAudioSource) {
        // Chưa có khung hình đầu → chưa có phiên: tiếng trước đó bị bỏ.
        guard let origin, let input = audioInputs[source], input.isReadyForMoreMediaData else { return }
        let pts = sample.presentationTimeStamp
        guard let unpaused = unpausedTime(of: pts, seconds: pts.seconds) else { return }
        let time = unpaused - origin.time
        // Nằm hẳn trước khung đầu → bỏ; vắt qua mốc 0 thì vẫn ghi, phiên (mở ở 0) tự cắt phần trước.
        let duration = sample.duration.isValid ? sample.duration : .zero
        guard time >= .zero || time + duration > .zero else { return }
        guard let copy = retimed(sample, to: time),
              let trimmed = trimmingOverlap(of: copy, previousEnd: audioEnds[source]) else { return }
        if input.append(trimmed) {
            let start = trimmed.presentationTimeStamp
            audioEnds[source] = trimmed.duration.isValid ? start + trimmed.duration : start
        }
    }

    /// Mẫu đầu sau khi tiếp tục thường chồng lên đuôi mẫu cuối trước lúc dừng (mẫu đó kéo quá mốc dừng):
    /// cắt bỏ phần chồng thay vì bỏ cả mẫu. Chồng ≤ `audioOverlapTolerance` (sai số làm tròn) thì giữ nguyên.
    /// nil khi cả mẫu nằm trong phần đã ghi hoặc không cắt được.
    private func trimmingOverlap(of sample: CMSampleBuffer, previousEnd: CMTime?) -> CMSampleBuffer? {
        let time = sample.presentationTimeStamp
        guard let previousEnd, time + Self.audioOverlapTolerance < previousEnd else { return sample }
        guard let trimmed = sample.droppingLeadingAudio(previousEnd - time) else {
            logger.debug("Bỏ một mẫu âm thanh chồng lên mẫu trước")
            return nil
        }
        return trimmed
    }

    /// Mốc giờ host của mẫu sau khi trừ các khoảng tạm dừng trước nó (qua `RecordingClock.adjusted`);
    /// nil nếu rơi vào lúc dừng. `seconds`: `pts` tính bằng giây.
    private func unpausedTime(of pts: CMTime, seconds: Double) -> CMTime? {
        guard let adjusted = clock.adjusted(seconds) else { return nil }
        let removed = seconds - adjusted
        guard removed > 0 else { return pts }
        return pts - CMTime(seconds: removed, preferredTimescale: Self.secondsTimescale)
    }

    /// Bản sao của `sample` với mẫu đầu ở mốc `time`; mọi mốc PTS/DTS khác dời cùng một khoảng.
    private func retimed(_ sample: CMSampleBuffer, to time: CMTime) -> CMSampleBuffer? {
        let offset = sample.presentationTimeStamp - time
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

    private func reportFailureIfNeeded() {
        guard writer.status == .failed, !hasReportedFailure, !isFinished else { return }
        hasReportedFailure = true
        let error = writer.error ?? ScreenRecorderError.writerFailed(nil)
        logger.error("Ghi bản quay thất bại: \(error.localizedDescription, privacy: .public)")
        onFailure(error)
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
                             preferredTimescale: Self.secondsTimescale)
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

    /// Ghi lại khung cuối ở mốc dừng: nguồn chỉ giao khung khi màn hình đổi, nên nếu không thì
    /// track hình kết thúc ở khung cuối cùng thay vì lúc bấm dừng.
    private func holdLastFrame(until end: CMTime) {
        defer { lastVideo = nil } // trả surface về pool của nguồn
        guard let last = lastVideo, end > last.time, videoInput.isReadyForMoreMediaData,
              let copy = retimed(last.sample, to: end) else { return }
        if !videoInput.append(copy) {
            logger.error("Không ghi được khung cuối: \(self.writer.error?.localizedDescription ?? "?", privacy: .public)")
        }
    }

    private func completedResult() -> Result<URL, Error> {
        guard writer.status == .completed else {
            let error = writer.error ?? ScreenRecorderError.writerFailed(nil)
            logger.error("Chốt bản quay thất bại: \(error.localizedDescription, privacy: .public)")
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
