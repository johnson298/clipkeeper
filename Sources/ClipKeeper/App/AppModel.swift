import AppKit
import ClipKeeperCore
import Observation
import os

/// Nối Core (store, policy) với phần AppKit/SwiftUI.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let prefs = Preferences()
    @ObservationIgnored let store: ClipStore
    @ObservationIgnored private(set) var storageWarning: String?
    @ObservationIgnored let hotkeys = HotkeyCenter()
    @ObservationIgnored private var watcher: ClipboardWatcher?
    @ObservationIgnored private let logger = Logger(subsystem: "com.clipkeeper", category: "app")

    /// Tăng mỗi khi lịch sử thay đổi để UI tải lại.
    private(set) var revision = 0

    private init() {
        let (store, warning) = Self.makeStore()
        self.store = store
        storageWarning = warning
        store.historyLimit = prefs.historyLimit
    }

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipKeeper", isDirectory: true)
    }

    private static func makeStore() -> (ClipStore, String?) {
        let dir = supportDirectory
        let images = ImageStore(directory: dir.appendingPathComponent("Images", isDirectory: true))
        do {
            let (queue, recovered) = try AppDatabase.makeQueue(at: dir.appendingPathComponent("clips.sqlite"))
            let warning = recovered ? "Dữ liệu lịch sử bị hỏng nên đã được tạo mới (bản cũ được giữ lại trong thư mục dữ liệu)." : nil
            return (ClipStore(db: queue, images: images), warning)
        } catch {
            // Không mở được cả DB mới → chạy tạm trong bộ nhớ để app vẫn dùng được.
            let queue = (try? AppDatabase.makeInMemory()) ?? { fatalError("SQLite không khả dụng: \(error)") }()
            return (ClipStore(db: queue, images: images),
                    "Không mở được dữ liệu lịch sử (\(error.localizedDescription)). Lịch sử phiên này sẽ không được lưu.")
        }
    }

    func start() {
        let watcher = ClipboardWatcher { [weak self] snapshot in self?.handle(snapshot) }
        watcher.start()
        self.watcher = watcher
        registerHotkeys()
        if let storageWarning { showAlert(title: "ClipKeeper", message: storageWarning) }
    }

    func registerHotkeys() {
        for action in HotkeyAction.allCases {
            let ok = hotkeys.register(action, combo: prefs.combo(for: action)) { [weak self] in
                self?.perform(action)
            }
            if !ok { logger.error("Phím tắt \(action.rawValue, privacy: .public) đang bị app khác dùng") }
        }
    }

    func perform(_ action: HotkeyAction) {
        switch action {
        case .togglePanel: togglePanel()
        case .toggleStack: toggleStack()
        case .pasteNext: pasteNextInStack()
        }
    }

    // MARK: - Capture

    private func handle(_ snapshot: PasteboardSnapshot) {
        guard case let .capture(clip) = CapturePolicy.evaluate(snapshot, settings: prefs.captureSettings) else { return }
        let store = self.store
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let item = try store.insert(clip)
                await self?.didCapture(item)
            } catch {
                Logger(subsystem: "com.clipkeeper", category: "app")
                    .error("Lưu clip thất bại: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func didCapture(_ item: ClipItem) {
        revision += 1
        if prefs.playSound { NSSound(named: "Tink")?.play() }
    }

    func historyChanged() {
        revision += 1
    }

    func applyHistoryLimit() {
        store.historyLimit = prefs.historyLimit
        do { try store.prune() } catch { logger.error("Prune lỗi: \(error.localizedDescription, privacy: .public)") }
        historyChanged()
    }

    // MARK: - Actions (được nối ở các phần sau)

    func togglePanel() {}
    func toggleStack() {}
    func pasteNextInStack() {}
    func showSettings() {}

    func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
