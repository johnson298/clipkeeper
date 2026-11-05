import AppKit
import ClipKeeperCore
import CoreMedia
import OSLog
import ScreenCaptureKit

/// Thông số một lần quay.
@available(macOS 15.0, *)
struct RecordingOptions {
    let screen: NSScreen
    /// Điểm, gốc trên-trái, tương đối màn hình.
    let rect: CGRect
    let fps: Int
    let systemAudio: Bool
    let microphone: Bool
    /// Cửa sổ của app mình vẫn được quay (khung camera); mọi cửa sổ khác của app bị loại.
    let visibleWindowIDs: [CGWindowID]
}

enum ScreenRecorderError: LocalizedError {
    case alreadyStarted
    case emptyRegion
    case noFrames
    case cannotCreateWriter
    case writerFailed(String?)
    case cancelled

    var errorDescription: String? {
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

/// Quay một vùng màn hình (kèm âm thanh hệ thống / micro) ra file `.mov` qua ScreenCaptureKit + `RecordingSink`.
/// Tạm dừng liền mạch: mẫu trong lúc dừng bị bỏ, mẫu sau đó lùi mốc thời gian (`RecordingClock`).
///
/// Mỗi đối tượng dùng cho đúng một lần quay: `start` → (`pause`/`resume`)* → `stop` hoặc `cancel`.
/// Việc chốt file chỉ chạy một lần (`finishing`); `stop`/`cancel`/luồng tự dừng gọi sau đều dùng chung kết quả đó.
@available(macOS 15.0, *)
@MainActor
final class ScreenRecorder {
    private enum Phase { case idle, starting, recording, stopped }

    /// Số khung SCStream giữ sẵn — AVAssetWriter giữ pixel buffer tới khi mã hoá xong, độ sâu mặc định (3) dễ thiếu.
    private static let queueDepth = 6
    private static let audioSampleRate = 48_000
    private static let audioChannelCount = 2

    private let options: RecordingOptions
    private let outputURL: URL
    private let logger = Logger(subsystem: "com.clipkeeper", category: "recording")

    private var phase = Phase.idle
    private var stream: SCStream?
    private var sink: RecordingSink?
    private var finishing: Task<URL, Error>?
    /// Bản sao đồng hồ phía main để tính `elapsed`; nhận đúng các mốc pause/resume gửi cho sink.
    private var clock = RecordingClock()
    private var startTime: Double?
    private var stopTime: Double?
    /// Đã `cancel()`: file bị xoá, không báo `onUnexpectedStop`, `stop()` ném `cancelled`.
    private var isCancelled = false

    /// Luồng tự dừng (lỗi hệ thống, writer hỏng). Gọi trên main sau khi file đã được chốt;
    /// `stop()` gọi sau đó trả về đúng file đó (hoặc ném `noFrames` nếu chưa có khung).
    var onUnexpectedStop: ((Error) -> Void)?
    private(set) var isPaused = false

    /// Thời gian đã quay, trừ các khoảng tạm dừng; đứng yên sau khi dừng.
    var elapsed: TimeInterval {
        guard let startTime else { return 0 }
        return clock.elapsed(from: startTime, to: stopTime ?? Self.hostTime())
    }

    init(options: RecordingOptions, outputURL: URL) {
        self.options = options
        self.outputURL = outputURL
    }

    // MARK: - Điều khiển

    func start() async throws {
        guard phase == .idle else { throw ScreenRecorderError.alreadyStarted }
        guard !options.rect.isEmpty else { throw ScreenRecorderError.emptyRegion }
        phase = .starting
        do {
            let (filter, config) = try await makeCapture()
            try ensureStarting()
            try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let sink = try RecordingSink(url: outputURL, width: config.width, height: config.height,
                                         fps: Self.framesPerSecond(options.fps), audioSources: audioSources,
                                         clock: clock, onStop: { [weak self] error in
                                             Task { @MainActor [weak self] in self?.streamDidStop(with: error) }
                                         })
            self.sink = sink
            let stream = SCStream(filter: filter, configuration: config, delegate: sink)
            self.stream = stream
            for type in [SCStreamOutputType.screen] + audioSources {
                try stream.addStreamOutput(sink, type: type, sampleHandlerQueue: sink.queue)
            }
            try await stream.startCapture()
            try ensureStarting()
            startTime = Self.hostTime()
            phase = .recording
        } catch {
            await tearDownFailedStart()
            throw error
        }
    }

    /// Dừng được cả khi đang `start()`: đồng hồ main ghi lại, sink tạo sau nhận bản sao đồng hồ đó,
    /// nên UI và bản quay luôn khớp nhau.
    func pause() {
        guard phase == .starting || phase == .recording, !isPaused else { return }
        let now = Self.hostTime()
        clock.pause(at: now)
        sink?.pause(at: now)
        isPaused = true
    }

    func resume() {
        guard phase == .starting || phase == .recording, isPaused else { return }
        let now = Self.hostTime()
        clock.resume(at: now)
        sink?.resume(at: now)
        isPaused = false
    }

    /// Chốt file (.mov). Ném lỗi nếu chưa có khung hình nào. Gọi khi đang `start()` thì huỷ việc khởi động
    /// (`start()` tự dọn luồng + file) và ném `noFrames`.
    func stop() async throws -> URL {
        if phase == .starting { phase = .stopped }
        guard !isCancelled else { throw ScreenRecorderError.cancelled }
        guard let task = finish(discarding: false) else { throw ScreenRecorderError.noFrames }
        let url = try await task.value
        // `cancel()` có thể chen vào trong lúc chờ và xoá file.
        guard !isCancelled else { throw ScreenRecorderError.cancelled }
        return url
    }

    /// Dừng + xoá file. Huỷ khi đang `start()` thì `start()` tự dọn và ném `cancelled`.
    func cancel() async {
        isCancelled = true
        switch phase {
        case .idle, .starting:
            phase = .stopped
            return
        case .recording, .stopped:
            break
        }
        guard let task = finish(discarding: true) else { return }
        // Kết quả không quan trọng — chỉ cần chốt/huỷ xong rồi xoá (kể cả file đã chốt do luồng tự dừng).
        _ = try? await task.value
        guard FileManager.default.fileExists(atPath: outputURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: outputURL)
        } catch {
            logger.error("Không xoá được bản quay đã huỷ: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Nội bộ

    private var audioSources: [SCStreamOutputType] {
        (options.systemAudio ? [.audio] : []) + (options.microphone ? [.microphone] : [])
    }

    /// Bắt đầu chốt file (một lần duy nhất); lần gọi sau trả về cùng task. nil nếu chưa từng quay.
    private func finish(discarding: Bool) -> Task<URL, Error>? {
        if let finishing { return finishing }
        guard phase == .recording, let stream, let sink else { return nil }
        let stoppedAt = Self.hostTime()
        phase = .stopped
        stopTime = stoppedAt
        self.stream = nil
        let logger = logger
        let task = Task { @MainActor in
            do {
                try await stream.stopCapture()
            } catch {
                // Luồng đã tự dừng (lỗi) thì stopCapture báo lỗi — mẫu đã nhận vẫn chốt được.
                logger.debug("stopCapture: \(error.localizedDescription, privacy: .public)")
            }
            if discarding {
                await sink.discard()
                throw ScreenRecorderError.cancelled
            }
            return try await sink.finish(at: stoppedAt)
        }
        finishing = task
        return task
    }

    /// Luồng tự dừng: chốt những gì đã ghi rồi báo `onUnexpectedStop`. Bỏ qua nếu đã dừng/huỷ chủ động.
    private func streamDidStop(with error: Error) {
        guard finishing == nil, let task = finish(discarding: false) else { return }
        logger.error("Luồng quay tự dừng: \(error.localizedDescription, privacy: .public)")
        Task { @MainActor [weak self] in
            _ = try? await task.value
            guard let self, !self.isCancelled else { return }
            self.onUnexpectedStop?(error)
        }
    }

    private func ensureStarting() throws {
        guard phase == .starting else { throw ScreenRecorderError.cancelled }
    }

    private func tearDownFailedStart() async {
        phase = .stopped
        if let stream {
            // Có thể chưa từng chạy — lỗi ở đây không còn ý nghĩa.
            try? await stream.stopCapture()
        }
        await sink?.discard()
        stream = nil
        sink = nil
    }

    /// Filter loại app mình (trừ `visibleWindowIDs`) + cấu hình quay `rect` ở pixel gốc, kích thước chẵn.
    private func makeCapture() async throws -> (SCContentFilter, SCStreamConfiguration) {
        let (display, excluded) = try await ScreenCapturer.recordingTarget(for: options.screen)
        let windows = try await ScreenCapturer.shareableWindows(ids: options.visibleWindowIDs)
        let missing = Set(options.visibleWindowIDs).subtracting(windows.map(\.windowID))
        if !missing.isEmpty {
            logger.error("Không tìm thấy cửa sổ cần quay: \(missing.sorted(), privacy: .public)")
        }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: windows)
        let scale = CGFloat(filter.pointPixelScale)
        let fps = Self.framesPerSecond(options.fps)

        let config = SCStreamConfiguration()
        config.sourceRect = options.rect
        config.width = Self.evenPixels(options.rect.width * scale)
        config.height = Self.evenPixels(options.rect.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = Self.queueDepth
        config.showsCursor = true
        config.capturesAudio = options.systemAudio
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = options.microphone
        config.sampleRate = Self.audioSampleRate
        config.channelCount = Self.audioChannelCount
        return (filter, config)
    }

    /// H.264 cần kích thước chẵn: làm tròn tới số chẵn gần nhất, tối thiểu 2.
    private static func evenPixels(_ value: CGFloat) -> Int {
        max(2, Int((value / 2).rounded()) * 2)
    }

    private static func framesPerSecond(_ fps: Int) -> Int { max(1, fps) }

    /// Cùng nguồn giờ với PTS của mẫu SCStream (đồng hồ host), đơn vị giây.
    private static func hostTime() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }
}
