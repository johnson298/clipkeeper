import AppKit
import AVKit
import ClipKeeperCore

/// Lớp crop đặt trong `contentOverlayView` của `AVPlayerView`, căn theo vùng hình thật (`videoBounds`).
///
/// Hiện khi đang crop (`isCropping`) hoặc bản sửa đã có crop: ngoài vùng crop tối 50%, khung trắng, nhãn "W × H"
/// (pixel video). Chỉ khi `isCropping` mới có 8 tay nắm và nhận chuột: kéo tay nắm đổi cỡ, kéo trong khung để dời,
/// kéo ngoài khung để vẽ khung mới. Thả chuột → `onCommit(rect pixel)` một lần.
@MainActor
final class VideoCropOverlay: NSView {
    private static let dimAlpha: CGFloat = 0.5
    private static let handleSize: CGFloat = 8
    private static let handleTolerance: CGFloat = 7
    private static let labelPadding = CGSize(width: 6, height: 3)
    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    private enum DragMode {
        case resize(SelectionHandle)
        case move(original: CGRect, start: CGPoint)
        case create(start: CGPoint)
    }

    var edit: RecordingEdit? {
        didSet { if edit != oldValue { needsDisplay = true } }
    }

    var isCropping = false {
        didSet {
            guard isCropping != oldValue else { return }
            if !isCropping { cancelDrag() }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    /// Nhận rect crop theo pixel video (gốc trên-trái).
    var onCommit: ((CGRect) -> Void)?

    private weak var playerView: AVPlayerView?
    private var videoBoundsObservation: NSKeyValueObservation?
    private var draft: CGRect?
    private var dragMode: DragMode?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Gắn vào `contentOverlayView` của `playerView`, phủ kín và co giãn theo nó.
    func attach(to playerView: AVPlayerView) {
        guard let container = playerView.contentOverlayView else { return }
        self.playerView = playerView
        frame = container.bounds
        autoresizingMask = [.width, .height]
        container.addSubview(self)
        // `videoBounds` đổi khi item mới có kích thước hoặc khi khung xem đổi cỡ.
        videoBoundsObservation = playerView.observe(\.videoBounds) { [weak self] _, _ in
            DispatchQueue.main.async { self?.needsDisplay = true }
        }
    }

    // MARK: - Hình học

    /// Vùng hình thật trong toạ độ của lớp này; chưa có item thì tính theo tỉ lệ video (`.resizeAspect`).
    private var videoRect: CGRect {
        guard let edit else { return .zero }
        if let playerView, !playerView.videoBounds.isEmpty {
            return convert(playerView.videoBounds, from: playerView)
        }
        return AVMakeRect(aspectRatio: edit.videoSize, insideRect: bounds)
    }

    private var mapping: VideoFrameMapping? {
        guard let edit else { return nil }
        let mapping = VideoFrameMapping(videoRect: videoRect, videoSize: edit.videoSize)
        return mapping.isValid ? mapping : nil
    }

    /// Khung đang hiện (toạ độ view): đang kéo → bản nháp; có crop → crop; đang crop mà chưa có → nguyên khung.
    private func displayedRect(_ mapping: VideoFrameMapping) -> CGRect? {
        if let draft { return draft }
        if let crop = edit?.crop { return mapping.viewRect(forPixel: crop) }
        return isCropping ? mapping.videoRect : nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        needsDisplay = true
    }

    // MARK: - Vẽ

    override func draw(_ dirtyRect: NSRect) {
        guard let edit, let mapping, let rect = displayedRect(mapping) else { return }
        let dim = NSBezierPath(rect: mapping.videoRect)
        dim.append(NSBezierPath(rect: rect))
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(Self.dimAlpha).setFill()
        dim.fill()

        let frame = NSBezierPath(rect: rect.insetBy(dx: 0.75, dy: 0.75))
        frame.lineWidth = 1.5
        NSColor.white.setStroke()
        frame.stroke()

        if isCropping { drawHandles(around: rect) }
        drawSizeLabel(pixelSize(of: rect, mapping: mapping, edit: edit), near: rect)
    }

    private func drawHandles(around rect: CGRect) {
        for handle in SelectionHandle.allCases {
            let center = SelectionGeometry.position(of: handle, in: rect)
            let square = CGRect(x: center.x - Self.handleSize / 2, y: center.y - Self.handleSize / 2,
                                width: Self.handleSize, height: Self.handleSize)
            let path = NSBezierPath(roundedRect: square, xRadius: 1.5, yRadius: 1.5)
            NSColor.white.setFill()
            path.fill()
            NSColor.black.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    /// Cỡ pixel thật sẽ xuất (sau khi `setCrop` làm tròn số chẵn / bỏ crop quá nhỏ).
    private func pixelSize(of rect: CGRect, mapping: VideoFrameMapping, edit: RecordingEdit) -> CGSize {
        var preview = edit
        preview.setCrop(mapping.pixelRect(forView: rect))
        return preview.outputSize
    }

    private func drawSizeLabel(_ size: CGSize, near rect: CGRect) {
        let text = NSAttributedString(string: "\(Int(size.width)) × \(Int(size.height))", attributes: [
            .font: Self.labelFont, .foregroundColor: NSColor.white,
        ])
        let textSize = text.size()
        let box = CGSize(width: textSize.width + 2 * Self.labelPadding.width,
                         height: textSize.height + 2 * Self.labelPadding.height)
        // Ưu tiên ngay trên khung; không đủ chỗ thì vào trong góc trên-trái.
        let above = rect.minY - box.height - 4
        let origin = CGPoint(x: min(max(rect.minX, bounds.minX), bounds.maxX - box.width),
                             y: above >= bounds.minY ? above : rect.minY + 4)
        let background = NSBezierPath(roundedRect: CGRect(origin: origin, size: box), xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        background.fill()
        text.draw(at: CGPoint(x: origin.x + Self.labelPadding.width, y: origin.y + Self.labelPadding.height))
    }

    // MARK: - Chuột

    override func hitTest(_ point: NSPoint) -> NSView? {
        isCropping ? super.hitTest(point) : nil
    }

    override func resetCursorRects() {
        guard isCropping, let mapping else { return }
        addCursorRect(mapping.videoRect, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard isCropping, let mapping, let current = displayedRect(mapping) else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let handle = SelectionGeometry.handle(at: point, of: current, tolerance: Self.handleTolerance) {
            dragMode = .resize(handle)
        } else if current.contains(point) {
            dragMode = .move(original: current, start: point)
        } else if mapping.videoRect.contains(point) {
            dragMode = .create(start: point)
        } else {
            return
        }
        draft = current
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragMode, let mapping, let current = draft else { return }
        let point = convert(event.locationInWindow, from: nil)
        let bounds = mapping.videoRect
        switch dragMode {
        case .resize(let handle):
            draft = SelectionGeometry.resize(current, handle: handle, to: point, within: bounds)
        case .move(let original, let start):
            draft = SelectionGeometry.move(original, by: CGVector(dx: point.x - start.x, dy: point.y - start.y),
                                           within: bounds)
        case .create(let start):
            draft = SelectionGeometry.rect(from: start, to: point, within: bounds)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { cancelDrag() }
        guard dragMode != nil, let draft, let mapping, var next = edit else { return }
        // Click không kéo ở ngoài khung tạo rect rỗng → bỏ qua.
        guard SelectionGeometry.isUsable(draft) else { return }
        let pixel = mapping.pixelRect(forView: draft)
        next.setCrop(pixel)
        onCommit?(pixel)
        // Hiện ngay kết quả (SwiftUI đẩy `edit` mới vào ở lần cập nhật sau).
        edit = next
    }

    private func cancelDrag() {
        dragMode = nil
        draft = nil
        needsDisplay = true
    }
}
