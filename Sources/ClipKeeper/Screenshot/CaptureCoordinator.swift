import AppKit
import ClipKeeperCore
import os

/// Điều phối các hành động chụp màn hình từ phím tắt / menu.
@MainActor
final class CaptureCoordinator {
    private let output: ScreenshotOutput
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")
    private var isCapturing = false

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
        case .captureRegion, .captureWindow, .captureText, .quickCapture, .scrollingCapture:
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
}
