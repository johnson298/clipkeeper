import AppKit
import ClipKeeperCore

/// `recordRegion`: kéo chọn vùng quay có tay nắm, chốt bằng ↩ hoặc `confirmSelection()`.
/// `recordScreen`: màn hình dưới chuột sáng lên, click để quay nguyên màn đó.
enum OverlayMode { case annotate, quick, ocr, scrolling, recordRegion, recordScreen }

enum OverlayAction { case copy, save, print, pin }

enum OverlayResult {
    case cancelled
    /// Vùng chọn: điểm, gốc trên-trái, theo khung màn hình của `FrozenScreen`.
    case region(FrozenScreen, CGRect, [Annotation])
    /// ⌥⌘2: vùng chọn và nét theo toạ độ bàn làm việc của `DesktopCapture`, có thể vắt qua nhiều màn.
    case action(OverlayAction, DesktopCapture, CGRect, [Annotation])
}

/// Mỗi màn hình một panel không kích hoạt app (giữ focus của app đang dùng) hiển thị ảnh đóng băng để kéo chọn vùng.
/// Một cửa sổ không trải qua nhiều màn khi bật "Màn hình có Spaces riêng", nên ⌥⌘2 giữ một vùng chọn chung theo toạ độ
/// bàn làm việc và đồng bộ phần của nó xuống từng panel; chế độ khác chọn trong một màn.
@MainActor
final class CaptureOverlayController {
    private let screens: [FrozenScreen]
    private let desktop: DesktopCapture
    private let mode: OverlayMode
    private let prefs: Preferences
    private var panels: [KeyablePanel] = []
    private var views: [SelectionOverlayView] = []
    private var isFinished = false
    /// Phiên vẽ (⌥⌘2) trên mọi màn — giữ mạnh vì view chỉ giữ `mouseInterceptor` yếu.
    private var interaction: AnnotationInteraction?
    /// Vùng chọn ⌥⌘2, toạ độ bàn làm việc.
    private var desktopSelection: CGRect?
    /// Vùng chọn trước khi bắt đầu kéo vùng mới: click nhầm (không kéo) thì khôi phục, không mất vùng + nét đã vẽ.
    private var previousSelection: CGRect?
    /// Như `previousSelection` cho chọn vùng quay (một màn): click nhầm thì trả lại vùng cũ.
    private var previousRegion: (view: SelectionOverlayView, rect: CGRect)?

    var onFinish: (OverlayResult) -> Void = { _ in }

    init(screens: [FrozenScreen], mode: OverlayMode, prefs: Preferences) {
        self.screens = screens
        desktop = DesktopCapture(screens)
        self.mode = mode
        self.prefs = prefs
    }

    func show() {
        guard panels.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let keyIndex = screens.firstIndex { NSMouseInRect(mouse, $0.screen.frame, false) } ?? 0
        for (frozen, frame) in zip(screens, desktop.layout.frames) {
            let view = makeView(for: frozen, desktopFrame: frame)
            let panel = makePanel(for: frozen, content: view)
            views.append(view)
            panels.append(panel)
        }
        for (index, panel) in panels.enumerated() where index != keyIndex {
            panel.orderFrontRegardless()
        }
        guard panels.indices.contains(keyIndex) else { return }
        panels[keyIndex].makeKeyAndOrderFront(nil)
        panels[keyIndex].makeFirstResponder(views[keyIndex])
        if mode == .recordScreen { highlightScreen(views[keyIndex]) }
    }

    /// Chốt vùng quay đang chọn (`.recordRegion`) hoặc màn hình đang sáng (`.recordScreen`) — cho nút "Quay"
    /// của thanh chuẩn bị. false nếu chưa có vùng dùng được (lớp phủ vẫn mở).
    @discardableResult
    func confirmSelection() -> Bool {
        guard mode == .recordRegion || mode == .recordScreen, !isFinished else { return false }
        for view in views {
            guard let rect = view.selection, SelectionGeometry.isUsable(rect) else { continue }
            finish(.region(view.screenFrozen, rect, []))
            return true
        }
        return false
    }

    private func close() {
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels.removeAll()
        views.removeAll()
    }

    /// Kết thúc phiên với kết quả (đóng lớp phủ trước khi báo). Chốt ngay — gọi lại là bỏ qua — nhưng gỡ thanh công cụ,
    /// đóng panel và gọi `onFinish` ở lượt runloop sau: hàm này thường chạy ngay trong mouseUp/keyDown/nút bấm của
    /// chính view sắp bị gỡ. Coordinator vẫn bận (`isBusy`) tới khi `onFinish` chạy.
    func finish(_ result: OverlayResult) {
        guard !isFinished else { return }
        isFinished = true
        DispatchQueue.main.async { [self] in
            interaction?.invalidate()
            interaction = nil
            close()
            onFinish(result)
        }
    }

    // MARK: - Dựng

    private func makeView(for frozen: FrozenScreen, desktopFrame: CGRect) -> SelectionOverlayView {
        guard mode == .annotate else { return configure(SelectionOverlayView(frozen: frozen, mode: mode)) }
        let view = SelectionOverlayView(frozen: frozen, mode: mode, desktopOrigin: desktopFrame.origin)
        view.selectionLimit = desktop.layout.bounds.offsetBy(dx: -desktopFrame.minX, dy: -desktopFrame.minY)
        view.onSelectionEdited = { [weak self] edited in self?.selectionEdited(by: edited) }
        return configure(view)
    }

    private func configure(_ view: SelectionOverlayView) -> SelectionOverlayView {
        view.onSelectionBegan = { [weak self] began in self?.selectionBegan(on: began) }
        view.onSelectionEnded = { [weak self] source, rect in self?.selectionEnded(on: source, rect: rect) }
        view.onCancel = { [weak self] in self?.finish(.cancelled) }
        switch mode {
        case .recordRegion:
            view.onConfirm = { [weak self] in self?.confirmSelection() }
        case .recordScreen:
            view.onScreenHovered = { [weak self] hovered in self?.highlightScreen(hovered) }
            view.onScreenPicked = { [weak self] picked in self?.finish(.region(picked.screenFrozen, picked.bounds, [])) }
        case .annotate, .quick, .ocr, .scrolling:
            break
        }
        return view
    }

    private func makePanel(for frozen: FrozenScreen, content: NSView) -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: frozen.screen.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(frozen.screen.frame, display: false)
        // Không hiệu ứng mở cửa sổ (phóng to + mờ dần): nền là ảnh đóng băng y hệt màn hình nên trông như app bên dưới co lại.
        panel.animationBehavior = .none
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

    // MARK: - Hành vi sau khi thả chuột

    private func selectionBegan(on began: SelectionOverlayView) {
        guard mode == .annotate else {
            if mode == .recordRegion {
                previousRegion = views.lazy.compactMap { view in view.selection.map { (view: view, rect: $0) } }.first
            }
            for other in views where other !== began { other.selection = nil }
            return
        }
        previousSelection = desktopSelection
        interaction?.selectionDragBegan()
    }

    private func selectionEnded(on view: SelectionOverlayView, rect: CGRect) {
        guard SelectionGeometry.isUsable(rect) else {
            // Click không kéo: bỏ vùng, vẫn mở lớp phủ.
            if mode == .annotate { setDesktopSelection(nil) } else { view.selection = nil }
            restorePreviousSelection()
            return
        }
        switch mode {
        case .quick, .ocr, .scrolling:
            finish(.region(view.screenFrozen, rect, []))
        case .annotate:
            attachInteraction()
        case .recordRegion:
            previousRegion = nil // giữ lớp phủ để chỉnh tay nắm; chốt bằng ↩ / nút Quay
        case .recordScreen:
            break // click chọn màn hình đi qua `onScreenPicked`, không kéo vùng
        }
    }

    // MARK: - Chọn màn hình để quay

    private func highlightScreen(_ hovered: SelectionOverlayView) {
        for view in views {
            let target = view === hovered ? view.bounds : nil
            if view.selection != target { view.selection = target }
        }
    }

    // MARK: - Vùng chọn chung (⌥⌘2)

    private func selectionEdited(by view: SelectionOverlayView) {
        setDesktopSelection(view.selection?.offsetBy(dx: view.desktopOrigin.x, dy: view.desktopOrigin.y))
    }

    /// Đặt vùng chọn chung và đưa phần của nó (toạ độ từng view) xuống mọi màn.
    private func setDesktopSelection(_ rect: CGRect?) {
        desktopSelection = rect
        let scale = rect.map(desktop.outputScale(for:))
        for view in views {
            view.selection = rect?.offsetBy(dx: -view.desktopOrigin.x, dy: -view.desktopOrigin.y)
            if let scale { view.outputScale = scale }
        }
        interaction?.selectionChanged()
    }

    // MARK: - Vẽ tại chỗ (⌥⌘2)

    private func restorePreviousSelection() {
        if mode == .recordRegion, let previous = previousRegion {
            previousRegion = nil
            previous.view.selection = previous.rect
            return
        }
        guard mode == .annotate, let previous = previousSelection else { return }
        previousSelection = nil
        setDesktopSelection(previous)
        interaction?.selectionDidSettle()
    }

    /// Thả chuột lần đầu → mở thanh công cụ; kéo vùng mới (ở bất kỳ màn nào) giữ nguyên nét đã vẽ.
    private func attachInteraction() {
        previousSelection = nil
        if let interaction {
            interaction.selectionDidSettle()
            return
        }
        interaction = AnnotationInteraction(
            views: views, desktopBounds: desktop.layout.bounds, prefs: prefs,
            selection: { [weak self] in self?.desktopSelection },
            moveSelection: { [weak self] rect in self?.setDesktopSelection(rect) },
            onAction: { [weak self] action, annotations in
                guard let self, let selection = desktopSelection else { return }
                finish(.action(action, desktop, selection, annotations))
            },
            onCancel: { [weak self] in self?.finish(.cancelled) }
        )
    }
}
