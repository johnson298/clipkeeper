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
/// Mở từ bước chuẩn bị (xem trước, đặt vị trí) rồi giữ nguyên sang lúc quay — `place` dời vào vùng quay.
@MainActor
final class CameraBubbleWindow {
    private static let borderWidth: CGFloat = 2
    /// `startRunning`/`stopRunning` chặn luồng gọi: chạy trên hàng đợi riêng, tuần tự.
    private static let sessionQueue = DispatchQueue(label: "com.clipkeeper.camera-bubble")

    private var panel: NSPanel?
    private var preview: AVCaptureVideoPreviewLayer?
    private var session: AVCaptureSession?
    private var input: AVCaptureDeviceInput?
    /// `uniqueID` của camera đang mở.
    private(set) var deviceID: String?
    /// Ẩn lúc đang quay: cửa sổ vẫn giữ (để `windowID` trong filter của recorder còn hiệu lực), chỉ trong suốt + camera tắt.
    private(set) var isHidden = false

    /// Người gọi phải đã có quyền camera. Mở camera `deviceID` (nil / đã rút → mặc định) trong khung `frame` (toạ độ Cocoa).
    func show(at frame: CGRect, deviceID: String?, level: NSWindow.Level) throws {
        close()
        guard let device = MediaDevices.camera(id: deviceID) else { throw CameraBubbleError.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { throw CameraBubbleError.cannotAddInput }
        session.addInput(input)

        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        Self.mirror(preview)
        preview.masksToBounds = true
        preview.borderColor = NSColor.white.cgColor
        preview.borderWidth = Self.borderWidth
        view.layer?.addSublayer(preview)

        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.contentView = view

        self.panel = panel
        self.preview = preview
        self.session = session
        self.input = input
        self.deviceID = device.uniqueID
        self.isHidden = false
        place(at: frame, level: level)
        panel.orderFrontRegardless()
        Self.sessionQueue.async { session.startRunning() }
    }

    /// Khung hiện tại (toạ độ Cocoa); nil khi chưa mở.
    var frame: CGRect? { panel?.frame }

    /// Dời / đổi cỡ khung và đổi mức cửa sổ (trên lớp phủ chọn vùng khi chuẩn bị, `.statusBar` khi quay).
    func place(at frame: CGRect, level: NSWindow.Level) {
        guard let panel, let preview else { return }
        panel.level = level
        panel.setFrame(frame, display: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = CGRect(origin: .zero, size: frame.size)
        preview.cornerRadius = frame.width / 2
        CATransaction.commit()
    }

    /// Đổi camera ngay trong phiên đang chạy — giữ nguyên cửa sổ (nên vẫn nằm trong video đang quay) và vị trí.
    /// Camera mới không thêm được thì giữ camera cũ và ném lỗi.
    func switchDevice(to id: String?) throws {
        guard let session, let old = input else { throw CameraBubbleError.noCamera }
        guard let device = MediaDevices.camera(id: id) else { throw CameraBubbleError.noCamera }
        guard device.uniqueID != deviceID else { return }
        let new = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.removeInput(old)
        guard session.canAddInput(new) else {
            session.addInput(old)
            session.commitConfiguration()
            throw CameraBubbleError.cannotAddInput
        }
        session.addInput(new)
        session.commitConfiguration()
        input = new
        deviceID = device.uniqueID
        // Kết nối của preview được tạo lại theo camera mới: đặt lại ảnh gương.
        if let preview { Self.mirror(preview) }
    }

    /// Ẩn: trong suốt, không nhận chuột, camera dừng (đèn tắt). Hiện: chạy lại camera.
    func setHidden(_ hidden: Bool) {
        guard let panel, let session, hidden != isHidden else { return }
        isHidden = hidden
        panel.alphaValue = hidden ? 0 : 1
        panel.ignoresMouseEvents = hidden
        Self.sessionQueue.async { hidden ? session.stopRunning() : session.startRunning() }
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
        preview = nil
        input = nil
        deviceID = nil
        isHidden = false
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private static func mirror(_ preview: AVCaptureVideoPreviewLayer) {
        guard let connection = preview.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = true
    }
}
