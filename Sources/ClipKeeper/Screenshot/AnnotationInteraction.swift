import AppKit
import ClipKeeperCore
import SwiftUI

/// Phiên vẽ tại chỗ trên vùng chọn (⌥⌘2): chuột vẽ nét / dời vùng, phím tắt, ô nhập chữ, thanh công cụ.
/// Nét lưu theo toạ độ màn hình (điểm, gốc trên-trái) nên đổi/dời vùng chọn không làm nét dịch.
/// `CaptureOverlayController` giữ tham chiếu mạnh (view chỉ giữ `mouseInterceptor` yếu).
@MainActor
final class AnnotationInteraction: NSObject, OverlayMouseInterceptor, NSTextViewDelegate {
    private enum Key {
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let escape: UInt16 = 53
        static let space: UInt16 = 49
    }

    private enum Style {
        static let lineHeightFactor: CGFloat = 1.25 // khớp AnnotationRenderer.drawText
        static let editorMinWidth: CGFloat = 6
        static let editorBorder = NSColor.white.withAlphaComponent(0.55).cgColor
    }

    let view: SelectionOverlayView
    let model: AnnotationToolbarModel
    private let prefs: Preferences
    private let onAction: (OverlayAction, [Annotation]) -> Void
    private let onCancel: () -> Void
    private let toolbar: NSHostingView<AnnotationToolbar>
    private lazy var toolbarSize: CGSize = toolbar.fittingSize

    private var draft: Annotation?
    private var moveStart: (rect: CGRect, point: CGPoint)?
    private var editor: NSTextView?
    /// Mốc thời gian sự kiện đã chốt chữ — click đó chỉ để chốt, không mở ô mới.
    private var textCommitTimestamp: TimeInterval?
    private var keyMonitor: Any?
    private var isSpaceDown = false
    private var isToolbarSuppressed = false

    init(view: SelectionOverlayView, prefs: Preferences,
         onAction: @escaping (OverlayAction, [Annotation]) -> Void, onCancel: @escaping () -> Void) {
        self.view = view
        self.prefs = prefs
        self.onAction = onAction
        self.onCancel = onCancel
        let model = AnnotationToolbarModel(
            tool: prefs.annotationTool, colorIndex: prefs.annotationColorIndex, width: prefs.annotationWidth)
        self.model = model
        toolbar = NSHostingView(rootView: AnnotationToolbar(model: model))
        super.init()
        toolbar.appearance = NSAppearance(named: .darkAqua)
        // Hành động từ nút bấm: chạy sau khi SwiftUI xử lý xong cú click (lớp phủ sẽ bị gỡ).
        model.onAction = { [weak self] action in Task { @MainActor in self?.perform(action) } }
        model.onCancel = { [weak self] in Task { @MainActor in self?.onCancel() } }
        model.onStyleChanged = { [weak self] in self?.styleChanged() }
        model.onWillChangeHistory = { [weak self] in self?.commitText() }
        model.onDocumentChanged = { [weak self] in self?.view.needsDisplay = true }
        view.addSubview(toolbar)
        view.mouseInterceptor = self
        view.annotationDrawer = { [weak self] _ in self?.drawAnnotations() }
        view.onSelectionChanged = { [weak self] in self?.layoutToolbar() }
        installKeyMonitor()
        layoutToolbar()
    }

    /// Gỡ mọi thứ khỏi view; gọi trước khi đóng lớp phủ hoặc chuyển sang màn hình khác.
    func invalidate() {
        removeKeyMonitor()
        if let editor {
            self.editor = nil
            editor.delegate = nil
            editor.removeFromSuperview()
        }
        toolbar.removeFromSuperview()
        view.mouseInterceptor = nil
        view.annotationDrawer = nil
        view.onSelectionChanged = nil
        view.needsDisplay = true
    }

    // MARK: - Vùng chọn

    /// Bắt đầu kéo vùng chọn mới: chốt chữ, ẩn thanh công cụ tới khi thả chuột.
    func selectionDragBegan() {
        commitText()
        isToolbarSuppressed = true
        layoutToolbar()
    }

    /// Vùng chọn đã ổn định (thả chuột / khôi phục).
    func selectionDidSettle() {
        isToolbarSuppressed = false
        layoutToolbar()
    }

    private func layoutToolbar() {
        guard let selection = view.selection, !isToolbarSuppressed else {
            toolbar.isHidden = true
            return
        }
        let origin = SelectionGeometry.toolbarOrigin(for: selection, toolbarSize: toolbarSize, within: view.bounds)
        toolbar.frame = CGRect(origin: origin, size: toolbarSize)
        toolbar.isHidden = false
    }

    // MARK: - Hành động

    private func perform(_ action: OverlayAction) {
        commitText()
        onAction(action, model.document.annotations)
    }

    private func styleChanged() {
        prefs.annotationTool = model.tool
        prefs.annotationColorIndex = model.colorIndex
        prefs.annotationWidth = model.width
        guard let editor else { return }
        if model.tool == .text { applyStyle(to: editor) } else { commitText() }
    }

    private func drawAnnotations() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        var items = model.document.annotations
        if let draft { items.append(draft) }
        let frozen = view.screenFrozen
        AnnotationRenderer.draw(items, in: ctx, source: frozen.image, sourceScale: frozen.scale)
    }

    // MARK: - Chuột (OverlayMouseInterceptor)

    func mouseBegan(_ event: NSEvent, at point: CGPoint) -> Bool {
        // Click ra ngoài ô chữ đang mở → chốt chữ (cú click này không mở ô mới, xem `.text` dưới).
        commitText()
        if isSpaceHeld, let selection = view.selection {
            moveStart = (selection, point)
            NSCursor.closedHand.set()
            return true
        }
        switch model.tool {
        case .text:
            if event.timestamp != textCommitTimestamp { openEditor(at: point) }
        case .counter:
            model.document.add(Annotation(tool: .counter, color: model.color, width: model.width,
                                          points: [point], number: model.document.nextCounterNumber))
        default:
            draft = Annotation(tool: model.tool, color: model.color, width: model.width, points: [point])
        }
        return true
    }

    func mouseDragged(_ event: NSEvent, to point: CGPoint) {
        if let moveStart {
            let delta = CGVector(dx: point.x - moveStart.point.x, dy: point.y - moveStart.point.y)
            view.selection = SelectionGeometry.move(moveStart.rect, by: delta, within: view.bounds)
            return
        }
        guard let draft else { return }
        self.draft = draft.extended(to: point)
        view.needsDisplay = true
    }

    func mouseEnded(_ event: NSEvent, at point: CGPoint) {
        if moveStart != nil {
            moveStart = nil
            NSCursor.crosshair.set()
            return
        }
        guard let draft else { return }
        self.draft = nil
        let finished = draft.extended(to: point)
        if finished.isNegligible {
            view.needsDisplay = true // click không kéo: bỏ nét
        } else {
            model.document.add(finished)
        }
    }

    /// Space đang giữ: theo phím nhận được, dự phòng bằng trạng thái phím hệ thống (ô chữ nuốt mất sự kiện Space).
    private var isSpaceHeld: Bool {
        isSpaceDown || CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(Key.space))
    }

    // MARK: - Ô nhập chữ

    /// Ô chữ còn mở thì luôn giữ quyền nhận phím: mất focus (kéo tay nắm, click thanh công cụ…) thì lấy lại.
    private func focusEditor(_ editor: NSTextView) {
        guard let window = editor.window else { return }
        if !window.isKeyWindow { window.makeKey() }
        if window.firstResponder !== editor { window.makeFirstResponder(editor) }
    }

    /// NSTextView thật (TextKit 1) để bộ gõ tiếng Việt (Telex/VNI, chữ đánh dấu) hoạt động bình thường.
    private func openEditor(at point: CGPoint) {
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        let unlimited = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = unlimited
        textView.maxSize = unlimited
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.wantsLayer = true
        textView.layer?.borderColor = Style.editorBorder
        textView.layer?.borderWidth = 1
        textView.delegate = self
        let lineHeight = AnnotationRenderer.fontSize(for: model.width) * Style.lineHeightFactor
        // Click vào giữa dòng đầu cho tự nhiên.
        textView.frame = CGRect(x: point.x, y: point.y - lineHeight / 2, width: Style.editorMinWidth, height: lineHeight)
        applyStyle(to: textView)
        view.addSubview(textView)
        editor = textView
        view.window?.makeKey()
        view.window?.makeFirstResponder(textView)
    }

    private func applyStyle(to textView: NSTextView) {
        let size = AnnotationRenderer.fontSize(for: model.width)
        let color = NSColor(cgColor: model.color.cgColor) ?? .systemRed
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = size * Style.lineHeightFactor
        paragraph.maximumLineHeight = size * Style.lineHeightFactor
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: paragraph,
        ]
        textView.typingAttributes = attributes
        if let storage = textView.textStorage, !textView.hasMarkedText() {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
        textView.insertionPointColor = color
        textView.minSize = CGSize(width: Style.editorMinWidth, height: size * Style.lineHeightFactor)
        textView.sizeToFit()
    }

    func textDidChange(_ notification: Notification) {
        editor?.sizeToFit()
    }

    /// Chốt chữ đang gõ thành nét `.text` (rỗng thì bỏ). Gọi nhiều lần vô hại.
    private func commitText() {
        guard let textView = editor else { return }
        editor = nil
        textCommitTimestamp = NSApp.currentEvent?.timestamp
        let text = textView.string
        let origin = textOrigin(of: textView)
        textView.delegate = nil
        textView.removeFromSuperview()
        if view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.document.add(Annotation(tool: .text, color: model.color, width: model.width,
                                      points: [origin], text: text))
    }

    /// Gốc trên-trái cho AnnotationRenderer (baseline dòng đầu = gốc.y + ascent), lấy theo baseline thật của ô chữ
    /// để chữ không nhảy khi chốt.
    private func textOrigin(of textView: NSTextView) -> CGPoint {
        let inset = textView.textContainerOrigin
        let topLeft = CGPoint(x: textView.frame.minX + inset.x, y: textView.frame.minY + inset.y)
        let font = NSFont.systemFont(ofSize: AnnotationRenderer.fontSize(for: model.width))
        guard let layout = textView.layoutManager, layout.numberOfGlyphs > 0 else { return topLeft }
        let fragment = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let baseline = fragment.minY + layout.location(forGlyphAt: 0).y
        return CGPoint(x: topLeft.x, y: topLeft.y + baseline - font.ascender)
    }

    // MARK: - Phím

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Trả nil = đã xử lý. Quy tắc: ô chữ đang mở (dù mất focus) → phím thuộc về ô chữ, ↩/⌘C không bao giờ copy.
    /// Không có ô chữ: nuốt mọi phím khác để không kêu "bíp" (phím số 1…9 không dùng).
    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyUp {
            if event.keyCode == Key.space { isSpaceDown = false }
            return editor != nil ? event : nil
        }
        guard let editor else {
            handleOverlayKey(event)
            return nil
        }
        focusEditor(editor)
        guard let passed = handleEditorKey(event, editor: editor) else { return nil }
        // Sự kiện đã gắn với cửa sổ khác (panel màn hình khác đang key): đưa thẳng vào ô chữ.
        if passed.window === editor.window { return passed }
        editor.keyDown(with: passed)
        return nil
    }

    private func handleOverlayKey(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case Key.escape:
            onCancel()
            return
        case Key.returnKey, Key.enter:
            perform(.copy)
            return
        case Key.space:
            isSpaceDown = true
            return
        default:
            break
        }
        guard flags.contains(.command) else { return }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": perform(.copy)
        case "s": perform(.save)
        case "p": perform(.print)
        case "z": flags.contains(.shift) ? model.redo() : model.undo()
        default: break
        }
    }

    /// Đang gõ chữ: ↩ xuống dòng, Esc chốt, ⌘C/⌘V/⌘X/⌘A/⌘Z thao tác trong ô chữ (app không có menu Sửa).
    private func handleEditorKey(_ event: NSEvent, editor: NSTextView) -> NSEvent? {
        if editor.hasMarkedText() { return event } // bộ gõ đang ghép chữ: để nó xử lý ↩/Esc
        if event.keyCode == Key.escape {
            commitText()
            return nil
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) else { return event }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "v": editor.pasteAsPlainText(nil)
        case "a": editor.selectAll(nil)
        case "z": flags.contains(.shift) ? editor.undoManager?.redo() : editor.undoManager?.undo()
        case "s": perform(.save)
        case "p": perform(.print)
        default: break
        }
        return nil
    }
}
