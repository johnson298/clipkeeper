import AppKit
import ClipKeeperCore

/// View phủ một màn hình: vẽ ảnh đóng băng, làm tối ngoài vùng chọn, xử lý kéo chọn vùng.
/// Hệ toạ độ: flipped, điểm tương đối so với khung màn hình (gốc trên-trái) — cùng hệ với `SelectionGeometry`.
///
/// Điểm cắm cho Task 7/9: thêm subview (thanh công cụ) trực tiếp vào view này;
/// `annotationDrawer` vẽ nét chú thích (đã clip theo vùng chọn); `mouseInterceptor` nhận chuột bấm trong vùng chọn.
final class SelectionOverlayView: NSView {
    private enum Style {
        static let dimAlpha: CGFloat = 0.45
        static let handleSize: CGFloat = 8
        static let labelPadding: CGFloat = 6
        static let labelGap: CGFloat = 4
        static let handleTolerance: CGFloat = 6
        static let escapeKeyCode: UInt16 = 53
    }

    private let frozen: FrozenScreen
    private let mode: OverlayMode
    private let backdrop: NSImage
    private var dragOrigin: CGPoint?
    private var resizingHandle: SelectionHandle?

    /// Chỉ màn hình đang kéo có selection; màn hình khác chỉ tối.
    var selection: CGRect? {
        didSet {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    var onSelectionBegan: ((SelectionOverlayView) -> Void)?
    /// Gọi khi thả chuột; `rect` có thể chưa dùng được — bên nhận quyết định giữ hay bỏ.
    var onSelectionEnded: ((SelectionOverlayView, CGRect) -> Void)?
    var onCancel: (() -> Void)?
    /// Vẽ chú thích (Task 7), toạ độ như view, đã clip theo vùng chọn.
    var annotationDrawer: ((CGRect) -> Void)?
    /// Trả true nếu đã xử lý cú bấm trong vùng chọn (chế độ annotate), thay vì bắt đầu vùng chọn mới.
    var mouseInterceptor: ((NSEvent, CGPoint) -> Bool)?

    var screenFrozen: FrozenScreen { frozen }
    private var showsHandles: Bool { mode == .annotate }

    init(frozen: FrozenScreen, mode: OverlayMode) {
        self.frozen = frozen
        self.mode = mode
        self.backdrop = NSImage(cgImage: frozen.image, size: frozen.screen.frame.size)
        super.init(frame: NSRect(origin: .zero, size: frozen.screen.frame.size))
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
        drawSizeLabel(for: selection)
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
        let w = Int((selection.width * frozen.scale).rounded())
        let h = Int((selection.height * frozen.scale).rounded())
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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        guard showsHandles, let selection else { return }
        let half = Style.handleTolerance
        for handle in SelectionHandle.allCases {
            let c = handleCenter(handle, of: selection)
            let rect = CGRect(x: c.x - half, y: c.y - half, width: half * 2, height: half * 2).intersection(bounds)
            addCursorRect(rect, cursor: Self.cursor(for: handle))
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
        let p = convert(event.locationInWindow, from: nil)
        if showsHandles, let selection {
            if let handle = SelectionGeometry.handle(at: p, of: selection, tolerance: Style.handleTolerance) {
                resizingHandle = handle
                return
            }
            if selection.contains(p), mouseInterceptor?(event, p) == true { return }
        }
        onSelectionBegan?(self)
        dragOrigin = p
        selection = CGRect(origin: p, size: .zero)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let handle = resizingHandle, let selection {
            self.selection = SelectionGeometry.resize(selection, handle: handle, to: p, within: bounds)
        } else if let dragOrigin {
            selection = SelectionGeometry.rect(from: dragOrigin, to: p, within: bounds)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil; resizingHandle = nil }
        guard dragOrigin != nil || resizingHandle != nil, let selection else { return }
        onSelectionEnded?(self, selection)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Style.escapeKeyCode {
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - Hình học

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
