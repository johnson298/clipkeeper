import AppKit
import ClipKeeperCore
import SwiftUI

@main
struct ClipKeeperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(model: model, prefs: model.prefs)
        } label: {
            Image(systemName: menuBarSymbol)
        }
    }

    private var menuBarSymbol: String {
        if model.stackController.isActive { return "square.stack.3d.up.fill" }
        if model.prefs.isPaused { return "pause.circle" }
        return "doc.on.clipboard"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.start()
        }
    }

    /// Còn video chưa lưu / đang quay thì hỏi trước khi thoát (`RecordingQuitGuard`).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            RecordingQuitGuard.reply(capture: AppModel.shared.captureCoordinator)
        }
    }
}

struct MenuBarContent: View {
    let model: AppModel
    @Bindable var prefs: Preferences

    private var stackTitle: String {
        let key = prefs.combo(for: .toggleStack).display
        return model.stackController.isActive ? "Tắt Paste Stack (\(key))" : "Bật Paste Stack (\(key))"
    }

    private static let captureActions: [HotkeyAction] = [
        .captureScreen, .captureRegion, .captureWindow, .captureText, .quickCapture, .scrollingCapture, .recordScreen,
    ]

    var body: some View {
        Button("Mở lịch sử (\(prefs.combo(for: .togglePanel).display))") { model.togglePanel() }
        Button(stackTitle) { model.toggleStack() }
        Divider()
        Menu("Chụp màn hình") {
            ForEach(Self.captureActions, id: \.self) { action in
                Button("\(action.title) (\(prefs.combo(for: action).display))") { model.performCapture(action) }
            }
        }
        Divider()
        Toggle("Tạm dừng ghi clipboard", isOn: $prefs.isPaused)
        Divider()
        Button("Cài đặt…") { model.showSettings() }
            .keyboardShortcut(",")
        Button("Thoát ClipKeeper") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
