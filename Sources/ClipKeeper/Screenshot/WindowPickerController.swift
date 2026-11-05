import AppKit
import ClipKeeperCore
import ScreenCaptureKit

enum WindowPickResult {
    case cancelled
    case window(SCWindow)
    /// Click vào chỗ không có cửa sổ: chụp cả màn hình chứa điểm này (toạ độ AppKit).
    case screen(NSPoint)
}

/// Mỗi màn hình một panel trong suốt: rê chuột phủ xanh cửa sổ trên cùng dưới con trỏ, click chọn, Esc huỷ.
@MainActor
final class WindowPickerController {
    private let windows: [SCWindow]
    private var panels: [KeyablePanel] = []
    private var views: [WindowPickerView] = []
    private var isFinished = false
    private var hovered: SCWindow?

    var onFinish: (WindowPickResult) -> Void = { _ in }

    init(windows: [SCWindow]) {
        self.windows = windows
    }

    func show() {
        guard panels.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let keyIndex = NSScreen.screens.firstIndex { NSMouseInRect(mouse, $0.frame, false) } ?? 0
        for screen in NSScreen.screens {
            let view = WindowPickerView(screenFrame: screen.frame)
            view.onMouseMoved = { [weak self] in self?.updateHover() }
            view.onClick = { [weak self] in self?.click() }
            view.onCancel = { [weak self] in self?.finish(.cancelled) }
            views.append(view)
            panels.append(makePanel(for: screen, content: view))
        }
        for (index, panel) in panels.enumerated() where index != keyIndex { panel.orderFrontRegardless() }
        guard panels.indices.contains(keyIndex) else { return }
        panels[keyIndex].makeKeyAndOrderFront(nil)
        panels[keyIndex].makeFirstResponder(views[keyIndex])
        updateHover()
    }

    private func makePanel(for screen: NSScreen, content: NSView) -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: screen.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.setFrame(screen.frame, display: false)
        panel.animationBehavior = .none // không hiệu ứng mở cửa sổ (trông như màn hình co lại)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        return panel
    }

    // MARK: - Chuột

    private var primaryScreenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    private func window(at mouse: NSPoint) -> SCWindow? {
        let point = WindowGeometry.cgPoint(fromCocoa: mouse, primaryScreenHeight: primaryScreenHeight)
        return WindowGeometry.topmostIndex(at: point, in: windows.map(\.frame)).map { windows[$0] }
    }

    private func updateHover() {
        hovered = window(at: NSEvent.mouseLocation)
        let name = hovered?.owningApplication?.applicationName
        for view in views {
            let rect = hovered.map {
                WindowGeometry.viewRect(
                    forCGFrame: $0.frame, primaryScreenHeight: primaryScreenHeight, screenFrame: view.screenFrame)
            }
            view.setHighlight(rect, label: name)
        }
    }

    private func click() {
        let mouse = NSEvent.mouseLocation
        if let target = window(at: mouse) {
            finish(.window(target))
        } else {
            finish(.screen(mouse))
        }
    }

    /// Đóng bộ chọn từ bên ngoài (vd. đổi chế độ chọn vùng quay); báo `.cancelled`.
    func cancel() {
        finish(.cancelled)
    }

    private func finish(_ result: WindowPickResult) {
        guard !isFinished else { return }
        isFinished = true
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels.removeAll()
        views.removeAll()
        onFinish(result)
    }
}

/// View flipped phủ một màn hình, vẽ khung xanh + nhãn tên app của cửa sổ đang rê tới.
final class WindowPickerView: NSView {
    private enum Style {
        static let fillAlpha: CGFloat = 0.25
        static let borderWidth: CGFloat = 2
        static let labelInset: CGFloat = 8
        static let labelPadX: CGFloat = 8
        static let labelPadY: CGFloat = 3
        static let labelFontSize: CGFloat = 12
        static let escapeKeyCode: UInt16 = 53
    }

    let screenFrame: CGRect
    var onMouseMoved: (() -> Void)?
    var onClick: (() -> Void)?
    var onCancel: (() -> Void)?
    private var highlight: CGRect?
    private var label: String?

    init(screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(frame: NSRect(origin: .zero, size: screenFrame.size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setHighlight(_ rect: CGRect?, label: String?) {
        guard rect != highlight || label != self.label else { return }
        highlight = rect
        self.label = label
        needsDisplay = true
    }

    // Tracking area activeAlways: app đang inactive (nonactivating panel) vẫn nhận mouseMoved.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { onMouseMoved?() }
    override func mouseEntered(with event: NSEvent) { onMouseMoved?() }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Style.escapeKeyCode {
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let highlight else { return }
        let accent = NSColor(Theme.accent)
        accent.withAlphaComponent(Style.fillAlpha).setFill()
        highlight.fill()
        let border = NSBezierPath(rect: highlight.insetBy(dx: Style.borderWidth / 2, dy: Style.borderWidth / 2))
        border.lineWidth = Style.borderWidth
        accent.setStroke()
        border.stroke()
        drawLabel(in: highlight, accent: accent)
    }

    private func drawLabel(in rect: CGRect, accent: NSColor) {
        guard let label, !label.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Style.labelFontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let text = NSAttributedString(string: label, attributes: attributes)
        let size = text.size()
        let capsule = CGRect(
            x: rect.minX + Style.labelInset, y: rect.minY + Style.labelInset,
            width: size.width + Style.labelPadX * 2, height: size.height + Style.labelPadY * 2)
        accent.setFill()
        NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2).fill()
        text.draw(at: CGPoint(x: capsule.minX + Style.labelPadX, y: capsule.minY + Style.labelPadY))
    }
}
