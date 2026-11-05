import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Lỗi khi dựng bản xem trước hoặc xuất bản quay đã sửa.
public enum VideoExportError: LocalizedError, Equatable {
    case nothingToExport, noVideoTrack, cannotCreateSession, failed(String), cancelled
    /// Bản sửa dài hơn `GifPlan.maxDuration`.
    case gifTooLong
    /// File đích trùng với bản quay gốc.
    case overwritesSource

    public var errorDescription: String? {
        switch self {
        case .nothingToExport: "Không còn đoạn nào để xuất."
        case .noVideoTrack: "Bản quay không có hình."
        case .cannotCreateSession: "Không thể khởi tạo phiên xuất video."
        case .failed(let reason): "Xuất video thất bại: \(reason)"
        case .cancelled: "Đã huỷ xuất video."
        case .gifTooLong: "GIF chỉ hỗ trợ video tối đa 60 giây — hãy cắt ngắn hoặc lưu MP4."
        case .overwritesSource: "Không thể lưu đè lên chính bản quay gốc — hãy chọn tên khác."
        }
    }
}

/// Bản dựng đã áp dụng cắt/tốc độ/crop, dùng cho phát thử và xuất.
public struct VideoPreview: @unchecked Sendable {
    public let composition: AVComposition
    /// nil khi không crop.
    public let videoComposition: AVVideoComposition?
}

/// Áp dụng `RecordingEdit` lên bản quay và xuất ra MP4/MOV/GIF.
public enum VideoExporter {
    private static let timescale: CMTimeScale = 600
    private static let fallbackFrameRate: Float = 30
    private static let maximumFrameRate: Float = 60
    private static let progressInterval: UInt64 = 100_000_000

    // MARK: - Preview

    /// Ghép các `pieces` của `edit` (insertTimeRange + scaleTimeRange) cho video và MỌI track âm thanh nguồn; crop qua videoComposition.
    public static func makePreview(asset: AVAsset, edit: RecordingEdit) async throws -> VideoPreview {
        guard !edit.isEmpty else { throw VideoExportError.nothingToExport }
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoExportError.noVideoTrack
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio)

        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoExportError.cannotCreateSession
        }
        let transform = try await sourceVideo.load(.preferredTransform)
        video.preferredTransform = transform

        var pairs: [(source: AVAssetTrack, target: AVMutableCompositionTrack)] = [(sourceVideo, video)]
        for track in sourceAudio {
            guard let target = composition.addMutableTrack(withMediaType: .audio,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw VideoExportError.cannotCreateSession
            }
            pairs.append((track, target))
        }

        var sourceRanges: [CMTimeRange] = []
        for pair in pairs {
            sourceRanges.append(try await pair.source.load(.timeRange))
        }

        var cursor = CMTime.zero
        for piece in edit.pieces {
            let range = CMTimeRange(start: time(piece.sourceStart), end: time(piece.sourceEnd))
            for (pair, available) in zip(pairs, sourceRanges) {
                try insert(range, of: pair.source, available: available, into: pair.target,
                           at: cursor, speed: piece.speed.rawValue)
            }
            cursor = cursor + scaled(range.duration, speed: piece.speed.rawValue)
        }

        let videoComposition = try await makeVideoComposition(
            for: edit, track: video, transform: transform, duration: composition.duration,
            frameRate: sourceVideo.load(.nominalFrameRate))
        return VideoPreview(composition: composition, videoComposition: videoComposition)
    }

    /// Chèn phần giao của `range` với vùng có dữ liệu của track nguồn, rồi đổi tốc độ phần vừa chèn.
    private static func insert(_ range: CMTimeRange, of source: AVAssetTrack, available: CMTimeRange,
                               into target: AVMutableCompositionTrack, at cursor: CMTime, speed: Double) throws {
        let clipped = range.intersection(available)
        guard !clipped.isEmpty, clipped.duration > .zero else { return }
        let lead = scaled(clipped.start - range.start, speed: speed)
        let insertAt = cursor + lead
        try target.insertTimeRange(clipped, of: source, at: insertAt)
        guard speed != 1 else { return }
        target.scaleTimeRange(CMTimeRange(start: insertAt, duration: clipped.duration),
                              toDuration: scaled(clipped.duration, speed: speed))
    }

    private static func makeVideoComposition(for edit: RecordingEdit, track: AVCompositionTrack,
                                             transform: CGAffineTransform, duration: CMTime,
                                             frameRate: Float) -> AVVideoComposition? {
        guard let crop = edit.crop else { return nil }
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        // Toạ độ của video composition có gốc trên-trái, trùng với `crop`.
        layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -crop.minX, y: -crop.minY)),
                           at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]

        let fastest = edit.pieces.map(\.speed.rawValue).max() ?? 1
        let source = frameRate > 0 ? frameRate : fallbackFrameRate
        let rate = min(maximumFrameRate, max(1, (source * Float(fastest)).rounded()))

        let composition = AVMutableVideoComposition()
        composition.renderSize = crop.size
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
        composition.instructions = [instruction]
        return composition
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: timescale)
    }

    private static func scaled(_ duration: CMTime, speed: Double) -> CMTime {
        speed == 1 ? duration : CMTimeMultiplyByFloat64(duration, multiplier: 1 / speed)
    }

    // MARK: - Xuất

    /// Cách xử lý khi tên đích đã có file lúc chốt.
    public enum ExistingFilePolicy: Sendable {
        /// Thay file đang có.
        case replace
        /// Giữ file đang có, lưu sang tên kế tiếp " (2)", " (3)"… — kể cả khi file đó vừa được tạo trong lúc xuất
        /// (hai cửa sổ cùng lưu trong một giây).
        case keepBoth
    }

    /// Xuất ra `url` theo `format`; `progress` 0…1 gọi từ luồng bất kỳ. Huỷ Task → ném `.cancelled` và xoá file dở.
    /// Ghi vào file tạm cùng thư mục rồi mới đưa vào chỗ, nên file đích đang có không bao giờ bị hỏng khi xuất lỗi.
    /// Trả về URL thực sự đã lưu (khác `url` khi `.keepBoth` phải đổi tên).
    @discardableResult
    public static func export(asset: AVAsset, edit: RecordingEdit, format: VideoFormat, to url: URL,
                              ifExists policy: ExistingFilePolicy = .keepBoth,
                              progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if format == .gif, edit.outputDuration > GifPlan.maxDuration { throw VideoExportError.gifTooLong }
        if let source = (asset as? AVURLAsset)?.url, isSameFile(source, url) {
            throw VideoExportError.overwritesSource
        }
        let preview = try await makePreview(asset: asset, edit: edit)
        let staging = stagingURL(for: url)
        do {
            try Task.checkCancellation()
            switch format {
            case .mp4: try await exportMovie(preview, fileType: .mp4, size: edit.outputSize, to: staging,
                                             progress: progress)
            case .mov: try await exportMovie(preview, fileType: .mov, size: edit.outputSize, to: staging,
                                             progress: progress)
            case .gif: try await exportGif(preview, duration: edit.outputDuration,
                                           size: edit.outputSize, to: staging, progress: progress)
            }
            try Task.checkCancellation()
            let saved = try commit(staging, to: url, policy: policy)
            progress(1)
            return saved
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw mapped(error)
        }
    }

    /// File tạm ẩn cạnh `url` (cùng ổ đĩa, để thay thế nguyên tử).
    private static func stagingURL(for url: URL) -> URL {
        let name = ".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString)"
        return url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
    }

    /// Đưa file tạm vào chỗ `url` theo `policy`; trả về URL đã lưu.
    private static func commit(_ staging: URL, to url: URL, policy: ExistingFilePolicy) throws -> URL {
        switch policy {
        case .replace:
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: url)
            }
            return url
        case .keepBoth:
            for candidate in numberedCandidates(for: url) where try moveExclusively(staging, to: candidate) {
                return candidate
            }
            throw VideoExportError.failed("không tìm được tên file còn trống")
        }
    }

    /// Số tên thử tối đa khi `.keepBoth` (" (2)" … " (n)").
    private static let maxNameAttempts = 1_000

    /// `url`, rồi " (n+1)", " (n+2)"… — tên đã có đuôi " (n)" thì đếm tiếp từ n thay vì thêm đuôi mới.
    private static func numberedCandidates(for url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let ext = url.pathExtension
        var stem = url.deletingPathExtension().lastPathComponent
        var next = 2
        if stem.hasSuffix(")"), let open = stem.range(of: " (", options: .backwards),
           let number = Int(stem[open.upperBound..<stem.index(before: stem.endIndex)]), number >= 2 {
            next = number + 1
            stem = String(stem[..<open.lowerBound])
        }
        let named = { (name: String) in
            ext.isEmpty ? folder.appendingPathComponent(name) : folder.appendingPathComponent(name).appendingPathExtension(ext)
        }
        return [url] + (next..<(next + maxNameAttempts)).map { named("\(stem) (\($0))") }
    }

    /// Đổi tên `staging` → `target` chỉ khi `target` chưa có (nguyên tử với `RENAME_EXCL`, không có khoảng hở
    /// giữa kiểm tra và đổi tên). false = tên đã có người dùng.
    private static func moveExclusively(_ staging: URL, to target: URL) throws -> Bool {
        let result = staging.withUnsafeFileSystemRepresentation { from in
            target.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return EINVAL }
                return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
        switch result {
        case 0:
            return true
        case EEXIST:
            return false
        case ENOTSUP:
            // Ổ đĩa không hỗ trợ RENAME_EXCL (một số ổ mạng): kiểm tra rồi chuyển — moveItem không ghi đè.
            guard !FileManager.default.fileExists(atPath: target.path) else { return false }
            do {
                try FileManager.default.moveItem(at: staging, to: target)
                return true
            } catch CocoaError.fileWriteFileExists {
                return false
            }
        default:
            throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO)
        }
    }

    private static func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = lhs.standardizedFileURL.resolvingSymlinksInPath()
        let right = rhs.standardizedFileURL.resolvingSymlinksInPath()
        if left.path == right.path { return true }
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let a = try? left.resourceValues(forKeys: key).fileResourceIdentifier,
              let b = try? right.resourceValues(forKeys: key).fileResourceIdentifier else { return false }
        return a.isEqual(b)
    }

    private static func mapped(_ error: Error) -> VideoExportError {
        if let error = error as? VideoExportError { return error }
        if error is CancellationError { return .cancelled }
        return .failed(error.localizedDescription)
    }

    // MARK: MP4 / MOV

    /// Giữ phiên xuất để đọc tiến độ / huỷ từ luồng khác (AVAssetExportSession tự an toàn luồng cho các thao tác này).
    private final class SessionBox: @unchecked Sendable {
        let session: AVAssetExportSession
        init(_ session: AVAssetExportSession) { self.session = session }
    }

    /// `size`: kích thước khung xuất (sau crop) — quá giới hạn H.264 thì xuất HEVC để giữ nguyên độ phân giải
    /// (preset H.264 sẽ thu nhỏ khung, vd. 5K → 3840 px).
    private static func exportMovie(_ preview: VideoPreview, fileType: AVFileType, size: CGSize, to url: URL,
                                    progress: @escaping @Sendable (Double) -> Void) async throws {
        let audioTracks = preview.composition.tracks(withMediaType: .audio)
        var asset: AVAsset = preview.composition
        var exportProgress = progress
        var mixURL: URL?
        defer { if let mixURL { try? FileManager.default.removeItem(at: mixURL) } }

        // AVAssetExportSession giữ nguyên từng track âm thanh (đã kiểm chứng bằng test),
        // nên trộn trước thành một track để bản xuất luôn có ≤ 1 track âm thanh.
        if audioTracks.count > 1 {
            let mixed = FileManager.default.temporaryDirectory
                .appendingPathComponent("ClipKeeper-mix-\(UUID().uuidString).caf")
            mixURL = mixed
            let mixer = try AudioMixdown(composition: preview.composition, tracks: audioTracks, to: mixed) {
                progress($0 * mixdownShare)
            }
            try await mixer.run()
            asset = try await replacingAudio(of: preview.composition, with: mixed)
            exportProgress = { progress(mixdownShare + $0 * (1 - mixdownShare)) }
        }

        let preset = H264Limits.fits(size) ? AVAssetExportPresetHighestQuality : AVAssetExportPresetHEVCHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw VideoExportError.cannotCreateSession
        }
        guard session.supportedFileTypes.contains(fileType) else {
            throw VideoExportError.failed("máy này không hỗ trợ xuất video \(Int(size.width))×\(Int(size.height)) px")
        }
        session.outputURL = url
        session.outputFileType = fileType
        session.audioTimePitchAlgorithm = .spectral
        session.videoComposition = preview.videoComposition
        try await run(SessionBox(session), progress: exportProgress)
    }

    /// Phần tiến độ dành cho bước trộn âm thanh. Cả hai bước đều tỉ lệ với thời lượng; bước trộn
    /// giải mã mọi track âm thanh + đổi tốc độ `.spectral`, nên chiếm khoảng một phần tư thời gian.
    private static let mixdownShare = 0.25

    /// Bản sao của `composition` với mọi track âm thanh thay bằng một track từ file đã trộn (giữ nguyên track video).
    private static func replacingAudio(of composition: AVComposition, with mixed: URL) async throws -> AVComposition {
        guard let copy = composition.mutableCopy() as? AVMutableComposition else {
            throw VideoExportError.cannotCreateSession
        }
        for track in copy.tracks(withMediaType: .audio) { copy.removeTrack(track) }
        let mixedAsset = AVURLAsset(url: mixed)
        guard let source = try await mixedAsset.loadTracks(withMediaType: .audio).first else { return copy }
        guard let target = copy.addMutableTrack(withMediaType: .audio,
                                                preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoExportError.cannotCreateSession
        }
        try target.insertTimeRange(try await source.load(.timeRange), of: source, at: .zero)
        return copy
    }

    private static func run(_ box: SessionBox, progress: @escaping @Sendable (Double) -> Void) async throws {
        let poller = Task {
            while !Task.isCancelled {
                progress(Double(box.session.progress))
                try? await Task.sleep(nanoseconds: progressInterval)
            }
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                box.session.exportAsynchronously { continuation.resume() }
                // Huỷ tới trước khi phiên bắt đầu thì onCancel đã chạy sớm; huỷ lại cho chắc.
                if Task.isCancelled { box.session.cancelExport() }
            }
        } onCancel: {
            box.session.cancelExport()
        }
        // Dừng hẳn poller để không có giá trị tiến độ nào tới sau `progress(1)`.
        poller.cancel()
        await poller.value

        switch box.session.status {
        case .completed: return
        case .cancelled: throw VideoExportError.cancelled
        default:
            if Task.isCancelled { throw VideoExportError.cancelled }
            throw VideoExportError.failed(box.session.error?.localizedDescription ?? "không rõ nguyên nhân")
        }
    }

    // MARK: Trộn âm thanh

    /// Đọc mọi track âm thanh của composition (đã áp tốc độ, pitch `.spectral`) qua
    /// `AVAssetReaderAudioMixOutput` và ghi thành một track LPCM duy nhất vào file CAF tạm.
    private final class AudioMixdown: @unchecked Sendable {
        private static var settings: [String: Any] { [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ] }

        private let reader: AVAssetReader
        private let output: AVAssetReaderAudioMixOutput
        private let writer: AVAssetWriter
        private let input: AVAssetWriterInput
        private let duration: Double
        private let progress: @Sendable (Double) -> Void
        private let queue = DispatchQueue(label: "ClipKeeper.AudioMixdown")
        private let lock = NSLock()
        private var isCancelled = false
        private var isDone = false

        init(composition: AVComposition, tracks: [AVAssetTrack], to url: URL,
             progress: @escaping @Sendable (Double) -> Void) throws {
            reader = try AVAssetReader(asset: composition)
            output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: Self.settings)
            output.audioTimePitchAlgorithm = .spectral
            guard reader.canAdd(output) else { throw VideoExportError.cannotCreateSession }
            reader.add(output)

            writer = try AVAssetWriter(outputURL: url, fileType: .caf)
            // Ghi LPCM (không nén) để tránh mã hoá AAC hai lần.
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
            var writerSettings = Self.settings
            writerSettings[AVChannelLayoutKey] = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: writerSettings)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw VideoExportError.cannotCreateSession }
            writer.add(input)

            duration = max(composition.duration.seconds, .ulpOfOne)
            self.progress = progress
        }

        func run() async throws {
            guard reader.startReading() else { throw failure(reader.error) }
            guard writer.startWriting() else { throw failure(writer.error) }
            writer.startSession(atSourceTime: .zero)

            let isSuccess = await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                    input.requestMediaDataWhenReady(on: queue) { [self] in
                        pump(continuation)
                    }
                }
            } onCancel: {
                lock.withLock { isCancelled = true }
            }

            if lock.withLock({ isCancelled }) || Task.isCancelled {
                reader.cancelReading()
                writer.cancelWriting()
                throw VideoExportError.cancelled
            }
            guard isSuccess else {
                let error = reader.error ?? writer.error
                reader.cancelReading()
                writer.cancelWriting()
                throw failure(error)
            }
            await writer.finishWriting()
            guard writer.status == .completed else { throw failure(writer.error) }
        }

        /// Chạy trên `queue`: chép mẫu tới khi input đầy, hết dữ liệu, lỗi hoặc bị huỷ.
        private func pump(_ continuation: CheckedContinuation<Bool, Never>) {
            while !isDone, input.isReadyForMoreMediaData {
                guard !lock.withLock({ isCancelled }),
                      let buffer = output.copyNextSampleBuffer() else {
                    finish(continuation, success: reader.status == .completed)
                    return
                }
                let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                if time.isFinite { progress(min(max(time / duration, 0), 1)) }
                guard input.append(buffer) else {
                    finish(continuation, success: false)
                    return
                }
            }
        }

        private func finish(_ continuation: CheckedContinuation<Bool, Never>, success: Bool) {
            isDone = true
            input.markAsFinished()
            continuation.resume(returning: success)
        }

        private func failure(_ error: Error?) -> VideoExportError {
            .failed(error?.localizedDescription ?? "không trộn được âm thanh")
        }
    }

    // MARK: GIF

    private static func exportGif(_ preview: VideoPreview, duration: Double, size: CGSize, to url: URL,
                                  progress: @escaping @Sendable (Double) -> Void) async throws {
        let times = GifPlan.frameTimes(duration: duration)
        guard !times.isEmpty else { throw VideoExportError.nothingToExport }
        // Ghi qua data consumer vào đúng file tạm của mình: destination theo URL tự tạo file ẩn riêng
        // cạnh đích và bỏ sót nó khi bị huỷ trước Finalize.
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let destination = CGImageDestinationCreateWithDataConsumer(
                  consumer, UTType.gif.identifier as CFString, times.count, nil) else {
            throw VideoExportError.cannotCreateSession
        }
        let fileProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / GifPlan.framesPerSecond],
        ] as CFDictionary

        let generator = AVAssetImageGenerator(asset: preview.composition)
        generator.videoComposition = preview.videoComposition
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = GifPlan.outputSize(for: size)
        let tolerance = CMTime(value: 1, timescale: CMTimeScale(GifPlan.framesPerSecond * 4))
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        for (index, seconds) in times.enumerated() {
            try Task.checkCancellation()
            let (image, _) = try await generator.image(at: time(seconds))
            // `image(at:)` là async nên không bọc được trong autoreleasepool; bọc phần ImageIO.
            autoreleasepool { CGImageDestinationAddImage(destination, image, frameProperties) }
            progress(Double(index + 1) / Double(times.count + 1))
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(destination) else {
            throw VideoExportError.failed("không ghi được file GIF")
        }
    }
}
