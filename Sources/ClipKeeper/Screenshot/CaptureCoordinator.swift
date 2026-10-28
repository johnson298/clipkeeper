import AppKit
import ClipKeeperCore
import os

/// Điều phối các hành động chụp màn hình từ phím tắt / menu.
@MainActor
final class CaptureCoordinator {
    private let output: ScreenshotOutput
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")
    private var isCapturing = false
    private var overlay: CaptureOverlayController?

    init(output: ScreenshotOutput) {
        self.output = output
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
        // Các case dưới đây là stub — Task 6–9 thay thế.
        case .quickCapture: startOverlay(mode: .quick)
        case .captureText: startOverlay(mode: .ocr)
        case .captureRegion, .captureWindow, .scrollingCapture:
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

    // MARK: - Lớp phủ chọn vùng

    /// Chụp đóng băng mọi màn hình rồi mở lớp phủ; `isCapturing` giữ true tới khi xử lý xong kết quả.
    private func startOverlay(mode: OverlayMode) {
        isCapturing = true
        Task {
            do {
                let screens = try await ScreenCapturer.captureScreens()
                let controller = CaptureOverlayController(screens: screens, mode: mode)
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
        guard case let .region(frozen, rect, annotations) = result else {
            isCapturing = false // huỷ: im lặng
            return
        }
        guard let cropped = ScreenshotComposer.compose(
            source: frozen.image, sourceScale: frozen.scale, selection: rect,
            annotations: annotations, watermark: nil, watermarkImage: nil)
        else {
            isCapturing = false
            reportFailure("Không cắt được vùng chọn", ScreenCaptureError.noImage)
            return
        }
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
