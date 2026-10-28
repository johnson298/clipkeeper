import AppKit
import ClipKeeperCore
import SwiftUI

/// NSPanel non-activating: nhận bàn phím nhưng không cướp "frontmost" của app đang dùng,
/// nên ⌘V gửi sau khi đóng panel rơi đúng vào ô đang nhập.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let model: PanelViewModel
    private let panel: KeyablePanel
    private var keyMonitor: Any?

    private enum Key {
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let escape: UInt16 = 53
        static let delete: UInt16 = 51
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
        static let p: UInt16 = 35
        static let e: UInt16 = 14
        static let k: UInt16 = 40
        static let m: UInt16 = 46
        static let n: UInt16 = 45
        /// Phím số 1…9 hàng trên.
        static let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    }

    init(model: PanelViewModel, imageURL: @escaping (ClipItem) -> URL?) {
        self.model = model
        panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: Theme.panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: HistoryPanelView(model: model, imageURL: imageURL))
    }

    var isVisible: Bool { panel.isVisible }

    /// Mở panel; `frontmost` là app đang dùng (panel non-activating nên nó vẫn đứng trước).
    func show(frontmost: NSRunningApplication?, startOnAppTab: Bool) {
        model.prepareForShow(
            frontmostBundleID: frontmost?.bundleIdentifier,
            frontmostAppName: frontmost?.localizedName,
            startOnAppTab: startOnAppTab
        )
        position()
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        removeKeyMonitor()
        model.closeOverlay()
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = Theme.panelSize
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + (visible.height - size.height) * 0.62
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Trả về true nếu phím đã được xử lý.
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch model.overlay {
        case .pinEditor:
            if event.keyCode == Key.escape { model.closeOverlay(); return true }
            return false
        case .transforms:
            return handleTransformKeys(event)
        case .merge:
            return handleMergeKeys(event)
        case .editor, .creator:
            if event.keyCode == Key.escape { model.closeOverlay(); return true }
            if flags.contains(.command), event.keyCode == Key.returnKey || event.keyCode == Key.enter {
                model.overlay == .creator ? model.saveNewPin() : model.saveEdit()
                return true
            }
            return false
        case .none:
            break
        }

        if flags.contains(.command) {
            return handleCommand(event)
        }
        let shift = flags.contains(.shift)
        switch event.keyCode {
        case Key.down: shift ? model.extendSelection(by: 1) : model.moveSelection(by: 1)
        case Key.up: shift ? model.extendSelection(by: -1) : model.moveSelection(by: -1)
        case Key.returnKey, Key.enter:
            model.pasteSelected(mode: flags.contains(.shift) ? .plainText : .original)
        case Key.escape:
            if model.query.isEmpty { hide() } else { model.query = "" }
        default:
            return false
        }
        return true
    }

    private func handleCommand(_ event: NSEvent) -> Bool {
        if let index = Key.digits.firstIndex(of: event.keyCode) {
            model.paste(at: index)
            return true
        }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case Key.p: model.togglePin()
        case Key.e: shift ? model.openEditor() : model.openPinEditor()
        case Key.m: model.openMerge()
        case Key.n: model.openCreator()
        case Key.k: model.openTransforms()
        case Key.delete: return model.handleDeleteShortcut()
        case Key.left: return model.handleFilterShortcut(by: -1)
        case Key.right: return model.handleFilterShortcut(by: 1)
        default: return false
        }
        return true
    }

    private func handleMergeKeys(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case Key.escape: model.closeOverlay()
        case Key.down: model.moveMerge(by: 1)
        case Key.up: model.moveMerge(by: -1)
        case Key.returnKey, Key.enter: model.applySelectedMerge()
        default: break // overlay dạng modal: nuốt phím để không gõ vào ô tìm (làm mất vùng chọn)
        }
        return true
    }

    private func handleTransformKeys(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case Key.escape: model.closeOverlay()
        case Key.down: model.moveTransform(by: 1)
        case Key.up: model.moveTransform(by: -1)
        case Key.returnKey, Key.enter: model.applySelectedTransform()
        default: return false
        }
        return true
    }
}
