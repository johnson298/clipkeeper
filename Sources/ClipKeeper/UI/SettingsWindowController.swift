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
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        SettingsTabs.items(model: model).forEach(tabs.addTabViewItem)
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        // Tab nằm giữa thanh công cụ, tiêu đề cửa sổ theo tên tab đang mở.
        window.toolbarStyle = .preference
        window.identifier = .settingsWindow
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
