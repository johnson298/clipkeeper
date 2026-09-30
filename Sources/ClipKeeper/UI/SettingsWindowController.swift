import AppKit
import SwiftUI

extension NSUserInterfaceItemIdentifier {
    static let settingsWindow = NSUserInterfaceItemIdentifier("clipkeeper.settings")
}

extension Notification.Name {
    /// Cửa sổ Settings sắp đóng — bộ ghi phím phải huỷ và trả lại phím tắt.
    static let settingsWillClose = Notification.Name("clipkeeper.settingsWillClose")
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.post(name: .settingsWillClose, object: nil)
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Cài đặt ClipKeeper"
        window.identifier = .settingsWindow
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: SettingsView(model: model, prefs: model.prefs))
        window.center()
        return window
    }
}
