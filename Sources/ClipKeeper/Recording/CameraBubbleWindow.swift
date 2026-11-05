import AppKit
@preconcurrency import AVFoundation
import ClipKeeperCore

enum CameraBubbleError: LocalizedError {
    case noCamera
    case cannotAddInput

    var errorDescription: String? {
        switch self {
        case .noCamera: "Không tìm thấy camera."
        case .cannotAddInput: "Không thể mở camera."
        }
    }
}

/// Khung camera tròn nổi, kéo được. Cửa sổ này KHÔNG bị loại khỏi video nên recorder quay luôn nó (qua `windowID`).
@MainActor
final class CameraBubbleWindow {
    private static let borderWidth: CGFloat = 2
    /// `startRunning`/`stopRunning` chặn luồng gọi: chạy trên hàng đợi riêng, tuần tự.
    private static let sessionQueue = DispatchQueue(label: "com.clipkeeper.camera-bubble")

    private var panel: NSPanel?
    private var session: AVCaptureSession?

    /// Người gọi phải đã có quyền camera. Mở camera mặc định, hiện khung tròn tại `CameraBubblePlacement.frame(in: region)` (toạ độ Cocoa).
    func show(in region: CGRect) throws {
        close()
        guard let device = AVCaptureDevice.default(for: .video) else { throw CameraBubbleError.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { throw CameraBubbleError.cannotAddInput }
        session.addInput(input)

        let frame = CameraBubblePlacement.frame(in: region)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        preview.cornerRadius = frame.width / 2
        preview.masksToBounds = true
        preview.borderColor = NSColor.white.cgColor
        preview.borderWidth = Self.borderWidth
        view.layer?.addSublayer(preview)

        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(frame, display: false)
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderFrontRegardless()

        self.panel = panel
        self.session = session
        Self.sessionQueue.async { session.startRunning() }
    }

    /// ID cửa sổ để `ScreenRecorder` đưa vào video; nil khi chưa mở.
    var windowID: CGWindowID? {
        guard let panel, panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    /// Dừng camera và đóng khung.
    func close() {
        if let session {
            Self.sessionQueue.async { session.stopRunning() }
        }
        session = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}
