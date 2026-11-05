import AppKit
import ClipKeeperCore

/// View phủ một màn hình: vẽ ảnh đóng băng, làm tối ngoài vùng chọn, xử lý kéo chọn vùng.
/// Hệ toạ độ: flipped, điểm tương đối so với khung màn hình (gốc trên-trái) — cùng hệ với `SelectionGeometry`.
///
/// Chế độ vẽ (⌥⌘2) cho vùng chọn vắt qua nhiều màn: `selectionLimit` là cả bàn làm việc (theo toạ độ view, có thể
/// vượt `bounds`), `selection` có thể tràn ra ngoài view. `annotationDrawer` vẽ nét chú thích (đã clip theo vùng chọn);
/// `mouseInterceptor` nhận chuột bấm trong vùng chọn, điểm theo toạ độ bàn làm việc (= điểm view + `desktopOrigin`).
@MainActor
protocol OverlayMouseInterceptor: AnyObject {
    /// true = đã nhận cú bấm (sẽ nhận tiếp dragged/ended), thay vì bắt đầu vùng chọn mới.
    func mouseBegan(_ event: NSEvent, at point: CGPoint) -> Bool
    func mouseDragged(_ event: NSEvent, to point: CGPoint)
    func mouseEnded(_ event: NSEvent, at point: CGPoint)
}

final class SelectionOverlayView: NSView {
    private enum Style {
        static let dimAlpha: CGFloat = 0.45
        static let handleSize: CGFloat = 8
        static let labelPadding: CGFloat = 6
        static let labelGap: CGFloat = 4
        static let handleTolerance: CGFloat = 6
        static let escapeKeyCode: UInt16 = 53
        static let returnKeyCodes: Set<UInt16> = [36, 76] // ↩ và Enter bàn phím số
    }

    private let frozen: FrozenScreen
    private let mode: OverlayMode
    /// Góc trên-trái màn hình này trên bàn làm việc (điểm).
    let desktopOrigin: CGPoint
    /// Vùng được phép kéo chọn (toạ độ view); mặc định chính màn hình này.
    var selectionLimit: CGRect
    /// Pixel/điểm cho nhãn kích thước — ảnh vắt qua màn khác độ nét xuất theo tỉ lệ khác màn này.
    var outputScale: CGFloat {
        didSet { needsDisplay = true }
    }
    private let backdrop: NSImage
    private var dragOrigin: CGPoint?
    private var resizingHandle: SelectionHandle?

    /// Chụp nhanh/chữ/cuộn: chỉ màn hình đang kéo có selection. Chế độ vẽ: mọi màn hiện phần của nó.
    var selection: CGRect? {
        didSet { needsDisplay = true }
    }

    var onSelectionBegan: ((SelectionOverlayView) -> Void)?
    /// Chuột của chính view này vừa đổi `selection` (kéo, đổi kích thước) — để đồng bộ sang màn khác.
    var onSelectionEdited: ((SelectionOverlayView) -> Void)?
    /// Gọi khi thả chuột; `rect` có thể chưa dùng được — bên nhận quyết định giữ hay bỏ.
    var onSelectionEnded: ((SelectionOverlayView, CGRect) -> Void)?
    var onCancel: (() -> Void)?
    /// ↩ (chọn vùng quay): xác nhận vùng đang chọn.
    var onConfirm: (() -> Void)?
    /// Chọn màn hình để quay (`.recordScreen`): chuột đi vào màn này / click lên màn này.
    var onScreenHovered: ((SelectionOverlayView) -> Void)?
    var onScreenPicked: ((SelectionOverlayView) -> Void)?
    /// Vẽ chú thích (Task 7), toạ độ như view, đã clip theo vùng chọn.
    var annotationDrawer: ((CGRect) -> Void)?
    /// Nhận chuột trong vùng chọn (chế độ annotate): `began` trả true thì mọi drag/up sau đó cũng chuyển cho nó.
    weak var mouseInterceptor: OverlayMouseInterceptor?
    private var isIntercepting = false
    private var resizeStartRect: CGRect?

    var screenFrozen: FrozenScreen { frozen }
    /// Khung màn hình này trên bàn làm việc.
    var frameOnDesktop: CGRect { CGRect(origin: desktopOrigin, size: bounds.size) }
    private var showsHandles: Bool { mode == .annotate || mode == .recordRegion }

    init(frozen: FrozenScreen, mode: OverlayMode, desktopOrigin: CGPoint = .zero) {
        self.frozen = frozen
        self.mode = mode
        self.desktopOrigin = desktopOrigin
        self.backdrop = NSImage(cgImage: frozen.image, size: frozen.screen.frame.size)
        let bounds = NSRect(origin: .zero, size: frozen.screen.frame.size)
        selectionLimit = bounds
        outputScale = frozen.scale
        super.init(frame: bounds)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Vẽ

    override func draw(_ dirtyRect: NSRect) {
        backdrop.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        let dim = NSBezierPath(rect: bounds)
        if let selection { dim.append(NSBezierPath(rect: selection)) }
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(Style.dimAlpha).setFill()
        dim.fill()
        guard let selection else { return }
        drawAnnotations(in: selection)
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 1
        border.stroke()
        if showsHandles { drawHandles(of: selection) }
        // Vắt qua nhiều màn: chỉ màn chứa góc trên-trái vẽ nhãn, tránh mỗi màn một nhãn.
        if selection.minX >= bounds.minX, selection.minX < bounds.maxX,
           selection.minY >= bounds.minY, selection.minY < bounds.maxY {
            drawSizeLabel(for: selection)
        }
    }

    private func drawAnnotations(in selection: CGRect) {
        guard let annotationDrawer else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: selection).addClip()
        annotationDrawer(selection)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawHandles(of selection: CGRect) {
        for handle in SelectionHandle.allCases {
            let c = handleCenter(handle, of: selection)
            let r = CGRect(x: c.x - Style.handleSize / 2, y: c.y - Style.handleSize / 2,
                           width: Style.handleSize, height: Style.handleSize)
            NSColor.white.setFill()
            NSBezierPath(rect: r).fill()
            NSColor.black.withAlphaComponent(0.5).setStroke()
            NSBezierPath(rect: r).stroke()
        }
    }

    /// Nhãn "W × H" theo pixel, đặt ngoài vùng chọn ở góc trên-trái (không đủ chỗ thì vào trong).
    private func drawSizeLabel(for selection: CGRect) {
        let w = Int((selection.width * outputScale).rounded())
        let h = Int((selection.height * outputScale).rounded())
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let text = NSAttributedString(string: "\(w) × \(h)", attributes: attributes)
        let textSize = text.size()
        let size = CGSize(width: textSize.width + Style.labelPadding * 2, height: textSize.height + 4)
        var origin = CGPoint(x: selection.minX, y: selection.minY - size.height - Style.labelGap)
        if origin.y < bounds.minY { origin.y = selection.minY + Style.labelGap }
        origin.x = min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
        let box = CGRect(origin: origin, size: size)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        text.draw(at: CGPoint(x: box.minX + Style.labelPadding, y: box.minY + 2))
    }

    // MARK: - Con trỏ

    // Tracking area (activeAlways) thay cho cursor rect: app không active / panel không key vẫn đổi con trỏ.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        if mode == .recordScreen { onScreenHovered?(self) }
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }

    private func updateCursor(at point: CGPoint) {
        // Trên thanh công cụ / ô nhập chữ (subview): con trỏ thường, không phải dấu cộng.
        if let sub = subviews.first(where: { !$0.isHidden && $0.frame.contains(point) }) {
            (sub is NSTextView ? NSCursor.iBeam : NSCursor.arrow).set()
            return
        }
        if mode == .recordScreen {
            NSCursor.pointingHand.set() // chọn cả màn hình, không kéo vùng
            return
        }
        if showsHandles, let selection,
           let handle = SelectionGeometry.handle(at: point, of: selection, tolerance: Style.handleTolerance) {
            Self.cursor(for: handle).set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private static func cursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch handle {
            case .topLeft: position = .topLeft
            case .top: position = .top
            case .topRight: position = .topRight
            case .right: position = .right
            case .bottomRight: position = .bottomRight
            case .bottom: position = .bottom
            case .bottomLeft: position = .bottomLeft
            case .left: position = .left
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        switch handle {
        case .top, .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        default: return .crosshair
        }
    }

    // MARK: - Chuột / phím

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if mode == .recordScreen {
            onScreenPicked?(self)
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if showsHandles, let selection {
            if let handle = SelectionGeometry.handle(at: p, of: selection, tolerance: Style.handleTolerance) {
                resizingHandle = handle
                resizeStartRect = selection
                return
            }
            if selection.contains(p), mouseInterceptor?.mouseBegan(event, at: desktopPoint(p)) == true {
                isIntercepting = true
                return
            }
        }
        onSelectionBegan?(self)
        dragOrigin = p
        edit(CGRect(origin: p, size: .zero))
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if isIntercepting {
            mouseInterceptor?.mouseDragged(event, to: desktopPoint(p))
        } else if let handle = resizingHandle, let start = resizeStartRect {
            // Luôn resize từ rect lúc bắt đầu kéo để kéo vượt cạnh đối diện không bị lệch.
            edit(SelectionGeometry.resize(start, handle: handle, to: p, within: selectionLimit))
        } else if let dragOrigin {
            // Kéo sang màn khác: AppKit vẫn gửi sự kiện cho view này, điểm nằm ngoài `bounds`.
            edit(SelectionGeometry.rect(from: dragOrigin, to: p, within: selectionLimit))
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil; resizingHandle = nil; resizeStartRect = nil }
        if isIntercepting {
            isIntercepting = false
            mouseInterceptor?.mouseEnded(event, at: desktopPoint(convert(event.locationInWindow, from: nil)))
            return
        }
        guard dragOrigin != nil || resizingHandle != nil, let selection else { return }
        onSelectionEnded?(self, selection)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Style.escapeKeyCode {
            onCancel?()
        } else if Style.returnKeyCodes.contains(event.keyCode), let onConfirm {
            onConfirm()
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - Hình học

    private func edit(_ rect: CGRect) {
        selection = rect
        onSelectionEdited?(self)
    }

    private func desktopPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x + desktopOrigin.x, y: p.y + desktopOrigin.y)
    }

    private func handleCenter(_ handle: SelectionHandle, of r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .top: CGPoint(x: r.midX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .right: CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .left: CGPoint(x: r.minX, y: r.midY)
        }
    }
}
