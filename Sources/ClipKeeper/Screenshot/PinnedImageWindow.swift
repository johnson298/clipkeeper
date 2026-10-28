import AppKit
import ClipKeeperCore
import os

/// Ảnh ghim nổi trên màn hình: kéo để dời, cuộn để phóng 25%–400% quanh con trỏ,
/// double-click hoặc Esc (khi đang focus) để đóng, chuột phải: Copy / Lưu / Đóng.
/// Ảnh ghim không watermark và không vào lịch sử; Copy/Lưu từ menu là thao tác chủ động nên đi qua `ScreenshotOutput`.
@MainActor
final class PinnedImageWindow: NSPanel {
    /// Giữ các cửa sổ đang mở (không ai khác giữ chúng); gỡ khi đóng.
    private static var openWindows: [PinnedImageWindow] = []
    /// Đặt bởi `CaptureCoordinator` để menu Copy/Lưu dùng chung đường xuất ảnh.
    static weak var output: ScreenshotOutput?

    private static let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")

    private let image: CGImage
    private let baseSize: CGSize
    private var zoom: CGFloat = 1

    /// `frame`: toạ độ toàn cục Cocoa (gốc dưới-trái), thường là đúng chỗ vùng chọn để ảnh "dính" tại chỗ.
    static func show(_ image: CGImage, scale: CGFloat, at frame: CGRect) {
        let window = PinnedImageWindow(image: image, scale: scale, origin: frame.origin)
        openWindows.append(window)
        // Không lấy focus phím của app đang dùng; click vào ảnh mới focus (để Esc đóng).
        window.orderFrontRegardless()
    }

    private init(image: CGImage, scale: CGFloat, origin: CGPoint) {
        self.image = image
        let pointScale = scale > 0 ? scale : 1
        baseSize = CGSize(width: CGFloat(image.width) / pointScale, height: CGFloat(image.height) / pointScale)
        super.init(contentRect: CGRect(origin: origin, size: baseSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.fullScreenAuxiliary]
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = PinnedImageView(image: NSImage(cgImage: image, size: baseSize))
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func close() {
        super.close()
        // Nhả tham chiếu sau khi sự kiện hiện tại (double-click, Esc, menu) xử lý xong — tránh giải phóng giữa chừng.
        Task { @MainActor [weak self] in Self.openWindows.removeAll { $0 === self } }
    }

    /// Phóng theo hệ số `factor` quanh `anchor` (toạ độ màn hình), kẹp 25%–400%.
    func zoom(by factor: CGFloat, around anchor: CGPoint) {
        let target = PinGeometry.clampZoom(zoom * factor)
        guard target != zoom else { return }
        zoom = target
        setFrame(PinGeometry.zoomedFrame(frame, baseSize: baseSize, zoom: target, anchor: anchor), display: true)
    }

    // MARK: - Menu chuột phải

    @objc func copyImage() {
        guard let output = Self.output else {
            Self.logger.error("Ảnh ghim: chưa có ScreenshotOutput")
            return
        }
        let image = self.image
        Task {
            if await output.copy(image) {
                ToastCenter.shared.show("Đã copy ảnh", symbol: "checkmark.circle.fill")
            }
        }
    }

    @objc func saveImage() {
        guard let output = Self.output else {
            Self.logger.error("Ảnh ghim: chưa có ScreenshotOutput")
            return
        }
        output.save(output.finalize(image))
    }

    @objc func closePin() { close() }
}

/// Nội dung cửa sổ ghim: vẽ ảnh vừa khung + viền mảnh để tách khỏi nội dung bên dưới.
private final class PinnedImageView: NSView {
    private static let escapeKeyCode: UInt16 = 53
    private static let wheelZoomStep: CGFloat = 0.1      // con lăn: ~10%/nấc
    private static let preciseZoomStep: CGFloat = 0.01   // trackpad: theo điểm cuộn

    private let image: NSImage

    init(image: NSImage) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: image.size))
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: bounds)
        NSColor.black.withAlphaComponent(0.25).setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            window?.close()
            return
        }
        window?.makeFirstResponder(self)
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? Self.preciseZoomStep : Self.wheelZoomStep
        let delta = event.scrollingDeltaY * step
        guard delta != 0, let pin = window as? PinnedImageWindow else { return }
        pin.zoom(by: exp(delta), around: NSEvent.mouseLocation)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Self.escapeKeyCode {
            window?.close()
        } else {
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            ("Copy", #selector(PinnedImageWindow.copyImage)),
            ("Lưu", #selector(PinnedImageWindow.saveImage)),
            ("Đóng", #selector(PinnedImageWindow.closePin)),
        ]
        for (title, action) in items {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = window
        }
        return menu
    }
}
