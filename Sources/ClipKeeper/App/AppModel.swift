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
    @ObservationIgnored let panelModel: PanelViewModel
    @ObservationIgnored private let panel: PanelController
    @ObservationIgnored let pasteService: PasteService
    @ObservationIgnored let screenshotOutput: ScreenshotOutput
    @ObservationIgnored let captureCoordinator: CaptureCoordinator
    let stackController: PasteStackController
    @ObservationIgnored private var watcher: ClipboardWatcher?
    /// Đang chờ ⌘C của Split Copy — tạm không ghi lịch sử từ watcher.
    @ObservationIgnored var isSplitting = false
    /// changeCount của lần copy do Split Copy tạo ra (không lưu nguyên khối).
    @ObservationIgnored var ignoredChangeCount: Int?
    @ObservationIgnored private var cleanupTimer: Timer?
    @ObservationIgnored private var captureQueue: AsyncStream<(RawPasteboard, CaptureSettings)>.Continuation?
    @ObservationIgnored private let logger = Logger(subsystem: "com.clipkeeper", category: "app")

    /// Tăng mỗi khi lịch sử thay đổi để UI tải lại.
    private(set) var revision = 0

    private init() {
        let (store, warning) = Self.makeStore()
        self.store = store
        storageWarning = warning
        store.historyLimit = prefs.historyLimit
        panelModel = PanelViewModel(store: store)
        panel = PanelController(model: panelModel, imageURL: { store.imageURL(for: $0) })
        pasteService = PasteService(store: store)
        stackController = PasteStackController(pasteService: pasteService)
        let output = ScreenshotOutput(
            store: store, prefs: prefs,
            onHistoryChanged: { AppModel.shared.historyChanged() },
            // Bản copy của chính app mang marker nên watcher bỏ qua — phải tự báo cho Paste Stack.
            onCaptured: { AppModel.shared.stackController.didCapture($0) }
        )
        screenshotOutput = output
        captureCoordinator = CaptureCoordinator(output: output, prefs: prefs, hotkeys: hotkeys)
        panelModel.onPaste = { [weak self] item, mode in self?.paste(item, mode: mode) }
        panelModel.onHistoryChanged = { [weak self] in self?.historyChanged() }
        panelModel.onPasteText = { [weak self] text in self?.pasteNewText(text) }
        panelModel.onCombineImages = { [weak self] items, layout in self?.combineImages(items, layout: layout) }
    }

    /// `CLIPKEEPER_DATA_DIR` cho phép chạy với dữ liệu riêng (test UI không đụng lịch sử thật).
    /// Chỉ bản debug mới đọc biến này — bản release luôn dùng thư mục thật, tránh vô tình chạy trên dữ liệu test.
    static var supportDirectory: URL {
        #if DEBUG
        if let custom = ProcessInfo.processInfo.environment["CLIPKEEPER_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
        startCapturePipeline()
        let watcher = ClipboardWatcher { [weak self] raw in self?.enqueue(raw) }
        watcher.start()
        self.watcher = watcher
        registerHotkeys()
        askForAccessibilityOnce()
        startAutoCleanup()
        cleanUpRawRecordings()
        #if DEBUG
        if CommandLine.arguments.contains("--show-panel") {
            Task { try? await Task.sleep(for: .milliseconds(500)); togglePanel() }
        }
        #endif
        if let storageWarning { showAlert(title: "Keeper", message: storageWarning) }
    }

    /// Đăng ký lại mọi phím tắt. Trả về các hành động không đăng ký được (bị app khác giữ).
    @discardableResult
    func registerHotkeys() -> [HotkeyAction] {
        HotkeyAction.allCases.filter { action in
            let ok = hotkeys.register(action, combo: prefs.combo(for: action)) { [weak self] in
                self?.perform(action)
            }
            if !ok { logger.error("Phím tắt \(action.rawValue, privacy: .public) đang bị app khác dùng") }
            return !ok
        }
    }

    func perform(_ action: HotkeyAction) {
        switch action {
        case .togglePanel: togglePanel()
        case .toggleStack: toggleStack()
        case .pasteNext: pasteNextInStack()
        case .splitCopy: splitCopy()
        case .captureScreen, .captureRegion, .captureWindow, .captureText, .quickCapture, .scrollingCapture,
             .recordScreen:
            performCapture(action)
        }
    }

    // MARK: - Capture

    /// Một consumer duy nhất xử lý lần lượt (chuyển ảnh → policy → lưu) nên thứ tự lưu = thứ tự copy.
    private func startCapturePipeline() {
        let (stream, continuation) = AsyncStream.makeStream(of: (RawPasteboard, CaptureSettings).self)
        captureQueue = continuation
        let store = self.store
        Task.detached(priority: .userInitiated) { [weak self] in
            let logger = Logger(subsystem: "com.clipkeeper", category: "capture")
            for await (raw, settings) in stream {
                guard case let .capture(clip) = CapturePolicy.evaluate(raw.makeSnapshot(), settings: settings) else {
                    continue
                }
                do {
                    let item = try store.insert(clip)
                    await self?.didCapture(item)
                } catch {
                    logger.error("Lưu clip thất bại: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func enqueue(_ raw: RawPasteboard) {
        guard !isSplitting, raw.changeCount != ignoredChangeCount else { return }
        captureQueue?.yield((raw, prefs.captureSettings))
    }

    private func didCapture(_ item: ClipItem) {
        historyChanged()
        if prefs.playSound { NSSound(named: "Tink")?.play() }
        stackController.didCapture(item)
    }

    func historyChanged() {
        revision += 1
        if panel.isVisible { panelModel.reload() }
    }

    // MARK: - Tự dọn theo thời gian

    static let cleanupInterval: TimeInterval = 3_600

    /// Xoá bản quay thô cũ hơn `RawRecordingCache.maxAge` (app thoát khi cửa sổ xem lại còn mở). Chạy lúc khởi động,
    /// trước khi có cửa sổ xem lại nào, ngoài luồng chính.
    private func cleanUpRawRecordings() {
        let logger = logger
        Task.detached(priority: .utility) {
            do {
                let folder = try RawRecordingCache.folderURL()
                let cutoff = Date().addingTimeInterval(-RawRecordingCache.maxAge)
                for url in try RawRecordingCache.staleFiles(in: folder, olderThan: cutoff) {
                    do {
                        try FileManager.default.removeItem(at: url)
                    } catch {
                        logger.error("Không xoá được bản quay thô cũ \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
            } catch {
                logger.error("Không dọn được bản quay thô: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func startAutoCleanup() {
        runAutoCleanup()
        let timer = Timer(timeInterval: Self.cleanupInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runAutoCleanup() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cleanupTimer = timer
    }

    func runAutoCleanup() {
        guard let cutoff = prefs.autoDeleteCutoff() else { return }
        do {
            if try store.pruneOlderThan(cutoff) > 0 { historyChanged() }
        } catch {
            logger.error("Tự dọn lỗi: \(error.localizedDescription, privacy: .public)")
        }
    }

    func applyHistoryLimit() {
        store.historyLimit = prefs.historyLimit
        do { try store.prune() } catch { logger.error("Prune lỗi: \(error.localizedDescription, privacy: .public)") }
        historyChanged()
    }

    // MARK: - Actions (được nối ở các phần sau)

    func togglePanel() {
        if panel.isVisible {
            panel.hide()
        } else {
            panel.show(frontmost: NSWorkspace.shared.frontmostApplication, startOnAppTab: prefs.openOnAppTab)
        }
    }

    /// Lưu đoạn text mới (kết quả gộp) vào lịch sử rồi dán.
    func pasteNewText(_ text: String) {
        do {
            let item = try store.insert(CapturePolicy.textClip(text))
            paste(item, mode: .original)
        } catch {
            panel.hide()
            ToastCenter.shared.show("Không lưu được mục gộp: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Paste

    func paste(_ item: ClipItem, mode: PasteMode) {
        panel.hide()
        stackController.suppressNextPaste()
        let effective: PasteMode = (mode == .original && prefs.alwaysPlainText && item.kind == .richText) ? .plainText : mode
        Task {
            let outcome = await pasteService.paste(item, mode: effective)
            report(outcome)
            historyChanged()
            stackController.restoreAfterPanelPaste()
        }
    }

    func report(_ outcome: PasteOutcome) {
        switch outcome {
        case .pasted:
            break
        case .copiedNeedsPermission:
            ToastCenter.shared.show(
                "Đã copy — bấm ⌘V để dán. Cấp quyền Accessibility để Keeper tự paste.",
                symbol: "hand.raised.fill",
                actionTitle: "Cấp quyền"
            ) { PasteService.openAccessibilitySettings() }
        case let .failed(message):
            ToastCenter.shared.show(message, symbol: "exclamationmark.triangle.fill")
        }
    }

    private func askForAccessibilityOnce() {
        let key = "askedAccessibility"
        guard !PasteService.isTrusted, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        PasteService.requestAccessibility()
    }

    func toggleStack() {
        stackController.toggle(order: prefs.stackOrder)
    }

    func pasteNextInStack() {
        stackController.pasteNext()
    }
    @ObservationIgnored private lazy var settingsWindow = SettingsWindowController(model: self)

    func showSettings() {
        panel.hide()
        settingsWindow.show()
    }

    func clearHistory() {
        do {
            try store.clearHistory(keepPinned: true)
            historyChanged()
        } catch {
            showAlert(title: "Không xoá được lịch sử", message: error.localizedDescription)
        }
    }

    func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
