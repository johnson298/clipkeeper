import AppKit
import ClipKeeperCore

enum OverlayMode { case annotate, quick, ocr, scrolling }

enum OverlayAction { case copy, save, print, pin }

enum OverlayResult {
    case cancelled
    /// Vùng chọn: điểm, gốc trên-trái, theo khung màn hình của `FrozenScreen`.
    case region(FrozenScreen, CGRect, [Annotation])
    case action(OverlayAction, FrozenScreen, CGRect, [Annotation])
}

/// Mỗi màn hình một panel không kích hoạt app (giữ focus của app đang dùng) hiển thị ảnh đóng băng để kéo chọn vùng.
@MainActor
final class CaptureOverlayController {
    private let screens: [FrozenScreen]
    private let mode: OverlayMode
    private let prefs: Preferences
    private var panels: [KeyablePanel] = []
    private var views: [SelectionOverlayView] = []
    private var isFinished = false
    /// Phiên vẽ (⌥⌘2) trên màn hình đang có vùng chọn — giữ mạnh vì view chỉ giữ `mouseInterceptor` yếu.
    private var interaction: AnnotationInteraction?
    /// Vùng chọn trước khi bắt đầu kéo vùng mới: click nhầm (không kéo) thì khôi phục, không mất vùng + nét đã vẽ.
    private var previousSelection: (view: SelectionOverlayView, rect: CGRect)?

    var onFinish: (OverlayResult) -> Void = { _ in }

    /// View của màn hình đang có vùng chọn — Task 7 gắn thanh công cụ vào đây.
    var activeView: SelectionOverlayView? { views.first { $0.selection != nil } }

    init(screens: [FrozenScreen], mode: OverlayMode, prefs: Preferences) {
        self.screens = screens
        self.mode = mode
        self.prefs = prefs
    }

    func show() {
        guard panels.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let keyIndex = screens.firstIndex { NSMouseInRect(mouse, $0.screen.frame, false) } ?? 0
        for frozen in screens {
            let view = makeView(for: frozen)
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

    private func makeView(for frozen: FrozenScreen) -> SelectionOverlayView {
        let view = SelectionOverlayView(frozen: frozen, mode: mode)
        view.onSelectionBegan = { [weak self] began in self?.selectionBegan(on: began) }
        view.onSelectionEnded = { [weak self] source, rect in self?.selectionEnded(on: source, rect: rect) }
        view.onCancel = { [weak self] in self?.finish(.cancelled) }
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
        if mode == .annotate {
            previousSelection = activeView.flatMap { view in view.selection.map { (view, $0) } }
            interaction?.selectionDragBegan()
        }
        for other in views where other !== began { other.selection = nil }
    }

    private func selectionEnded(on view: SelectionOverlayView, rect: CGRect) {
        guard SelectionGeometry.isUsable(rect) else {
            view.selection = nil // click không kéo: bỏ vùng, vẫn mở lớp phủ
            restorePreviousSelection()
            return
        }
        switch mode {
        case .quick, .ocr, .scrolling:
            finish(.region(view.screenFrozen, rect, []))
        case .annotate:
            attachInteraction(to: view)
        }
    }

    // MARK: - Vẽ tại chỗ (⌥⌘2)

    private func restorePreviousSelection() {
        guard mode == .annotate, let previous = previousSelection else { return }
        previousSelection = nil
        previous.view.selection = previous.rect
        interaction?.selectionDidSettle()
    }

    /// Thả chuột lần đầu → mở thanh công cụ; kéo lại trên cùng màn hình giữ nét; sang màn hình khác thì phiên mới.
    private func attachInteraction(to view: SelectionOverlayView) {
        previousSelection = nil
        if let interaction, interaction.view === view {
            interaction.selectionDidSettle()
            return
        }
        interaction?.invalidate()
        interaction = AnnotationInteraction(
            view: view, prefs: prefs,
            onAction: { [weak self, weak view] action, annotations in
                guard let self, let view, let selection = view.selection else { return }
                self.finish(.action(action, view.screenFrozen, selection, annotations))
            },
            onCancel: { [weak self] in self?.finish(.cancelled) }
        )
    }
}
