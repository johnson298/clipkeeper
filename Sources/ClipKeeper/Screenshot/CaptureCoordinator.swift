import AppKit
import ClipKeeperCore
import os

/// Điều phối các hành động chụp màn hình từ phím tắt / menu.
@MainActor
final class CaptureCoordinator {
    private let output: ScreenshotOutput
    private let prefs: Preferences
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")
    private var isCapturing = false
    private var overlay: CaptureOverlayController?
    private var windowPicker: WindowPickerController?

    init(output: ScreenshotOutput, prefs: Preferences) {
        self.output = output
        self.prefs = prefs
        PinnedImageWindow.output = output
    }

    /// Đang có lớp phủ / phiên cuộn / đang chụp.
    var isBusy: Bool { isCapturing }

    func run(_ action: HotkeyAction) {
        guard !isBusy else { return }
        guard ScreenCapturer.hasPermission else {
            ScreenCapturer.requestPermission()
            ToastCenter.shared.show(
                "Cần quyền Ghi màn hình", symbol: "hand.raised.fill", actionTitle: "Mở cài đặt"
            ) { ScreenCapturer.openPermissionSettings() }
            return
        }
        switch action {
        case .captureScreen: captureFullScreen()
        case .captureRegion: startOverlay(mode: .annotate)
        case .quickCapture: startOverlay(mode: .quick)
        case .captureText: startOverlay(mode: .ocr)
        case .captureWindow: startWindowPicker()
        // Stub — Task 9 thay thế.
        case .scrollingCapture:
            ToastCenter.shared.show("Sắp có")
        default: break
        }
    }

    private func captureFullScreen() {
        isCapturing = true
        let point = NSEvent.mouseLocation
        Task {
            defer { isCapturing = false }
            do {
                let frozen = try await ScreenCapturer.captureScreen(containing: point)
                if output.copy(output.finalize(frozen.image)) {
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
            let appName = window.owningApplication?.applicationName ?? window.title ?? "cửa sổ"
            Task {
                defer { isCapturing = false }
                do {
                    let image = try await ScreenCapturer.captureWindow(window)
                    if output.copy(output.finalize(image)) {
                        ToastCenter.shared.show("Đã copy cửa sổ \(appName)", symbol: "checkmark.circle.fill")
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
                    if output.copy(output.finalize(frozen.image)) {
                        ToastCenter.shared.show("Đã copy ảnh màn hình", symbol: "checkmark.circle.fill")
                    }
                } catch {
                    reportFailure("Không chụp được màn hình", error)
                }
            }
        }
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
        case let .region(frozen, rect, annotations):
            guard let cropped = compose(frozen, rect, annotations) else { return }
            regionFinished(cropped, mode: mode)
        case let .action(action, frozen, rect, annotations):
            guard let image = compose(frozen, rect, annotations) else { return }
            perform(action, image: image, frozen: frozen, rect: rect)
        }
    }

    /// Cắt vùng + vẽ nét (chưa watermark); lỗi thì báo và kết thúc phiên.
    private func compose(_ frozen: FrozenScreen, _ rect: CGRect, _ annotations: [Annotation]) -> CGImage? {
        let image = ScreenshotComposer.compose(
            source: frozen.image, sourceScale: frozen.scale, selection: rect,
            annotations: annotations, watermark: nil, watermarkImage: nil)
        if image == nil {
            isCapturing = false
            reportFailure("Không cắt được vùng chọn", ScreenCaptureError.noImage)
        }
        return image
    }

    /// ⌥⌘2: copy/lưu/in đi qua watermark; ghim dùng ảnh thô, không vào lịch sử.
    private func perform(_ action: OverlayAction, image: CGImage, frozen: FrozenScreen, rect: CGRect) {
        switch action {
        case .copy:
            if output.copy(output.finalize(image)) {
                ToastCenter.shared.show("Đã copy ảnh", symbol: "checkmark.circle.fill")
            }
            isCapturing = false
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
            PinnedImageWindow.show(image, scale: frozen.scale,
                                   at: PinGeometry.globalFrame(of: rect, inScreen: frozen.screen.frame))
            isCapturing = false
        }
    }

    private func regionFinished(_ cropped: CGImage, mode: OverlayMode) {
        switch mode {
        case .quick:
            if output.copy(output.finalize(cropped)) {
                ToastCenter.shared.show("Đã copy ảnh", symbol: "checkmark.circle.fill")
            }
            isCapturing = false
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
                if output.copy(text: text) {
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
