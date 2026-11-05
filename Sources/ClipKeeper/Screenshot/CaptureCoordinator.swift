import AppKit
import ClipKeeperCore
import os

/// Điều phối các hành động chụp màn hình từ phím tắt / menu.
@MainActor
final class CaptureCoordinator {
    private let output: ScreenshotOutput
    private let prefs: Preferences
    private let hotkeys: HotkeyCenter
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")
    private var isCapturing = false
    private var overlay: CaptureOverlayController?
    private var windowPicker: WindowPickerController?
    private var scrollSession: ScrollCaptureSession?
    /// `RecordingCoordinator` (macOS 15+), tạo khi bấm ⌥⌘7 lần đầu. Lưu kiểu `AnyObject` vì thuộc tính lưu trữ
    /// không gắn được `@available`.
    private var recordingStorage: AnyObject?

    init(output: ScreenshotOutput, prefs: Preferences, hotkeys: HotkeyCenter) {
        self.output = output
        self.prefs = prefs
        self.hotkeys = hotkeys
        PinnedImageWindow.output = output
    }

    /// Đang có lớp phủ / phiên cuộn / đang chụp / phiên quay (từ thanh chuẩn bị tới khi chốt file).
    var isBusy: Bool { isCapturing || isRecordingActive }

    private var isRecordingActive: Bool {
        guard #available(macOS 15, *), let recording = recordingStorage as? RecordingCoordinator else { return false }
        return recording.isActive
    }

    /// Đang ghi một bản quay (không tính bước chuẩn bị / đếm ngược) — thoát app lúc này sẽ mất nó.
    var isRecordingCapturing: Bool {
        guard #available(macOS 15, *), let recording = recordingStorage as? RecordingCoordinator else { return false }
        return recording.isCapturing
    }

    /// Thoát app: dừng phiên quay (nếu có) và bỏ bản đang ghi, chờ tới khi luồng + file được dọn.
    func shutDownRecording() async {
        guard #available(macOS 15, *), let recording = recordingStorage as? RecordingCoordinator else { return }
        await recording.shutDown()
    }

    func run(_ action: HotkeyAction) {
        if action == .recordScreen { return runRecording() }
        guard !isBusy, ensureScreenPermission() else { return }
        switch action {
        case .captureScreen: captureFullScreen()
        case .captureRegion: startOverlay(mode: .annotate)
        case .quickCapture: startOverlay(mode: .quick)
        case .captureText: startOverlay(mode: .ocr)
        case .captureWindow: startWindowPicker()
        case .scrollingCapture: startOverlay(mode: .scrolling)
        default: break
        }
    }

    /// Thiếu quyền Ghi màn hình → xin quyền + toast mở cài đặt, trả false.
    private func ensureScreenPermission() -> Bool {
        guard ScreenCapturer.hasPermission else {
            ScreenCapturer.requestPermission()
            ToastCenter.shared.show(
                "Cần quyền Ghi màn hình", symbol: "hand.raised.fill", actionTitle: "Mở cài đặt"
            ) { ScreenCapturer.openPermissionSettings() }
            return false
        }
        return true
    }

    // MARK: - Quay màn hình (⌥⌘7)

    /// Kiểm tra macOS 15 trước quyền Ghi màn hình. Phiên quay đang chạy thì ⌥⌘7 luôn tới nó (dừng / huỷ chuẩn bị),
    /// không bị `isBusy` chặn; lúc đó ⌥⌘1–6 bị bỏ qua vì `isBusy`.
    private func runRecording() {
        guard #available(macOS 15, *) else {
            ToastCenter.shared.show("Quay màn hình cần macOS 15 trở lên", symbol: "exclamationmark.triangle.fill")
            return
        }
        if let active = recordingStorage as? RecordingCoordinator, active.isActive {
            active.toggle()
            return
        }
        guard !isBusy, ensureScreenPermission() else { return }
        recordingCoordinator().toggle()
    }

    @available(macOS 15, *)
    private func recordingCoordinator() -> RecordingCoordinator {
        if let existing = recordingStorage as? RecordingCoordinator { return existing }
        let prefs = prefs
        let coordinator = RecordingCoordinator(prefs: prefs, hotkeys: hotkeys) { url in
            RecordingReviewController.open(rawURL: url, prefs: prefs)
        }
        recordingStorage = coordinator
        return coordinator
    }

    private func captureFullScreen() {
        isCapturing = true
        let point = NSEvent.mouseLocation
        Task {
            defer { isCapturing = false }
            do {
                let frozen = try await ScreenCapturer.captureScreen(containing: point)
                if await output.copy(frozen.image) {
                    ToastCenter.shared.show("Đã copy ảnh màn hình", symbol: "checkmark.circle.fill")
                }
            } catch {
                logger.error("Chụp màn hình lỗi: \(error.localizedDescription, privacy: .public)")
                ToastCenter.shared.show("Không chụp được màn hình: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    // MARK: - Chụp cửa sổ (⌥⌘3)

    /// `isCapturing` giữ true từ lúc bấm phím tới khi chụp xong / huỷ.
    private func startWindowPicker() {
        isCapturing = true
        Task {
            do {
                let windows = try await ScreenCapturer.shareableWindows()
                let picker = WindowPickerController(windows: windows)
                picker.onFinish = { [weak self] result in self?.windowPicked(result) }
                windowPicker = picker
                picker.show()
            } catch {
                isCapturing = false
                reportFailure("Không chụp được cửa sổ", error)
            }
        }
    }

    private func windowPicked(_ result: WindowPickResult) {
        windowPicker = nil // panel đã đóng trước khi gọi về đây
        switch result {
        case .cancelled:
            isCapturing = false
        case let .window(window):
            let message = Self.windowCopiedMessage(appName: window.owningApplication?.applicationName, title: window.title)
            Task {
                defer { isCapturing = false }
                do {
                    let image = try await ScreenCapturer.captureWindow(window)
                    if await output.copy(image) {
                        ToastCenter.shared.show(message, symbol: "checkmark.circle.fill")
                    }
                } catch {
                    reportFailure("Không chụp được cửa sổ", error)
                }
            }
        case let .screen(point):
            Task {
                defer { isCapturing = false }
                do {
                    let frozen = try await ScreenCapturer.captureScreen(containing: point)
                    if await output.copy(frozen.image) {
                        ToastCenter.shared.show("Đã copy ảnh màn hình", symbol: "checkmark.circle.fill")
                    }
                } catch {
                    reportFailure("Không chụp được màn hình", error)
                }
            }
        }
    }

    /// "Đã copy cửa sổ <tên app>"; tên app rỗng thì dùng tiêu đề cửa sổ, cả hai rỗng thì bỏ tên.
    private static func windowCopiedMessage(appName: String?, title: String?) -> String {
        let name = [appName, title]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return name.map { "Đã copy cửa sổ \($0)" } ?? "Đã copy cửa sổ"
    }

    // MARK: - Lớp phủ chọn vùng

    /// Chụp đóng băng mọi màn hình rồi mở lớp phủ; `isCapturing` giữ true tới khi xử lý xong kết quả.
    private func startOverlay(mode: OverlayMode) {
        isCapturing = true
        Task {
            do {
                let screens = try await ScreenCapturer.captureScreens()
                let controller = CaptureOverlayController(screens: screens, mode: mode, prefs: prefs)
                controller.onFinish = { [weak self] result in self?.overlayFinished(result, mode: mode) }
                overlay = controller
                controller.show()
            } catch {
                isCapturing = false
                reportFailure("Không chụp được màn hình", error)
            }
        }
    }

    private func overlayFinished(_ result: OverlayResult, mode: OverlayMode) {
        overlay = nil
        switch result {
        case .cancelled:
            isCapturing = false // huỷ: im lặng
        case let .region(frozen, rect, _) where mode == .scrolling:
            startScrollSession(on: frozen.screen, rect: rect)
        case let .region(frozen, rect, annotations):
            guard let cropped = compose(frozen, rect, annotations) else { return }
            regionFinished(cropped, mode: mode)
        case let .action(action, desktop, rect, annotations):
            let image = DesktopComposer.compose(screens: desktop.screens, selection: rect, annotations: annotations)
            guard let image = checkComposed(image) else { return }
            perform(action, image: image, desktop: desktop, rect: rect)
        }
    }

    // MARK: - Chụp cuộn (⌥⌘6)

    /// `isCapturing` giữ true suốt phiên, tới khi `finished` chạy.
    private func startScrollSession(on screen: NSScreen, rect: CGRect) {
        let session = ScrollCaptureSession(screen: screen, rect: rect, hotkeys: hotkeys) { [weak self] outcome in
            self?.scrollFinished(outcome)
        }
        scrollSession = session
        session.start()
    }

    private func scrollFinished(_ outcome: ScrollCaptureOutcome) {
        scrollSession = nil // viền + HUD đã đóng trước khi gọi về đây
        switch outcome {
        case .cancelled:
            isCapturing = false
        case let .failed(error):
            isCapturing = false
            reportFailure("Không chụp cuộn được", error)
        case let .image(image):
            copyImage(image, successMessage: "Đã copy ảnh cuộn \(image.height) px")
        }
    }

    /// Cắt vùng + vẽ nét (chưa watermark); lỗi thì báo và kết thúc phiên.
    private func compose(_ frozen: FrozenScreen, _ rect: CGRect, _ annotations: [Annotation]) -> CGImage? {
        checkComposed(ScreenshotComposer.compose(
            source: frozen.image, sourceScale: frozen.scale, selection: rect,
            annotations: annotations, watermark: nil, watermarkImage: nil))
    }

    /// Ảnh ghép nil → báo lỗi và kết thúc phiên.
    private func checkComposed(_ image: CGImage?) -> CGImage? {
        if image == nil {
            isCapturing = false
            reportFailure("Không cắt được vùng chọn", ScreenCaptureError.noImage)
        }
        return image
    }

    /// Copy ảnh (watermark + mã hoá ngoài main trong `output.copy`), toast chỉ khi thành công; xong thì tắt `isCapturing`.
    private func copyImage(_ image: CGImage, successMessage: String) {
        Task {
            defer { isCapturing = false }
            if await output.copy(image) {
                ToastCenter.shared.show(successMessage, symbol: "checkmark.circle.fill")
            }
        }
    }

    /// ⌥⌘2: copy/lưu/in đi qua watermark; ghim dùng ảnh thô, không vào lịch sử.
    private func perform(_ action: OverlayAction, image: CGImage, desktop: DesktopCapture, rect: CGRect) {
        switch action {
        case .copy:
            copyImage(image, successMessage: "Đã copy ảnh")
        case .save:
            output.save(output.finalize(image))
            isCapturing = false
        case .print:
            // Hộp thoại in là modal: chạy sau khi sự kiện phím/nút hiện tại xử lý xong.
            Task { @MainActor in
                defer { isCapturing = false }
                output.print(output.finalize(image))
            }
        case .pin:
            PinnedImageWindow.show(image, scale: desktop.outputScale(for: rect), at: desktop.layout.globalFrame(of: rect))
            isCapturing = false
        }
    }

    private func regionFinished(_ cropped: CGImage, mode: OverlayMode) {
        switch mode {
        case .quick:
            copyImage(cropped, successMessage: "Đã copy ảnh")
        case .ocr:
            recognizeText(in: cropped)
        default:
            isCapturing = false
        }
    }

    private func recognizeText(in image: CGImage) {
        Task {
            defer { isCapturing = false }
            do {
                let text = try await TextRecognizer.recognize(image)
                guard !text.isEmpty else {
                    ToastCenter.shared.show("Không tìm thấy chữ", symbol: "text.magnifyingglass")
                    return
                }
                if await output.copy(text: text) {
                    ToastCenter.shared.show("Đã copy \(text.count) ký tự", symbol: "checkmark.circle.fill")
                }
            } catch {
                reportFailure("Không nhận dạng được chữ", error)
            }
        }
    }

    private func reportFailure(_ message: String, _ error: Error) {
        logger.error("\(message, privacy: .public): \(error.localizedDescription, privacy: .public)")
        ToastCenter.shared.show("\(message): \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
    }
}
