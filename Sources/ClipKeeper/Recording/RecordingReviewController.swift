import AppKit
import AVFoundation
import Carbon.HIToolbox
import ClipKeeperCore
import OSLog
import SwiftUI

/// Cửa sổ "Xem lại video" cho một bản quay thô: phát, sửa, lưu (xuất) hoặc bỏ.
///
/// Mỗi cửa sổ giữ bản thô riêng. Bản thô bị xoá khi lưu xong hoặc khi người dùng chọn "Bỏ"; app thoát giữa chừng
/// thì bản thô ở lại và được dọn lúc khởi động sau 24 giờ (`AppModel.cleanUpRawRecordings`).
@MainActor
final class RecordingReviewController: NSWindowController, NSWindowDelegate {
    /// Giữ mạnh các cửa sổ đang mở; bỏ khi đóng.
    private static var openControllers: Set<RecordingReviewController> = []
    private static let logger = Logger(subsystem: "com.clipkeeper", category: "recording-review")
    /// Chiều cao ước lượng của thanh công cụ + thanh thời gian + thanh dưới (pt).
    private static let chromeHeight: CGFloat = 170
    private static let minimumContentSize = NSSize(width: 760, height: 460)
    /// Phần màn hình tối đa cửa sổ được chiếm.
    private static let screenFraction: CGFloat = 0.85
    /// Độ lệch giữa các cửa sổ mở chồng nhau.
    private static let cascadeOffset: CGFloat = 28

    private let rawURL: URL
    private let prefs: Preferences
    private let model: RecordingReviewModel
    private var keyMonitor: Any?
    private var exportTask: Task<Void, Never>?
    /// Đã lưu xong hoặc đã chọn "Bỏ": đóng không hỏi và xoá bản thô.
    private var isFinished = false

    // MARK: - Thoát app

    /// Số cửa sổ xem lại còn video chưa lưu (kể cả đang xuất dở).
    static var unsavedCount: Int { openControllers.filter { !$0.isFinished }.count }

    /// Thoát app: như chọn "Bỏ" ở mọi cửa sổ chưa lưu — huỷ lần xuất đang chạy và chờ nó dừng (bộ xuất tự xoá
    /// file tạm), rồi đóng cửa sổ và xoá bản thô.
    static func discardAll() async {
        for controller in openControllers where !controller.isFinished {
            await controller.discardForTermination()
        }
    }

    private func discardForTermination() async {
        if let exportTask {
            exportTask.cancel()
            await exportTask.value
        }
        if let window, let sheet = window.attachedSheet { window.endSheet(sheet) }
        finishAndClose()
    }

    // MARK: - Mở

    /// Đọc thời lượng / kích thước bản thô rồi mở cửa sổ; đọc lỗi thì toast (bản thô giữ lại để dọn sau).
    static func open(rawURL: URL, prefs: Preferences) {
        Task {
            let asset = AVURLAsset(url: rawURL)
            do {
                let edit = try await loadEdit(for: asset)
                let controller = RecordingReviewController(rawURL: rawURL, prefs: prefs, asset: asset, edit: edit)
                openControllers.insert(controller)
                controller.present()
            } catch {
                logger.error("Không mở được bản quay \(rawURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                ToastCenter.shared.show("Không mở được bản quay: \(error.localizedDescription)",
                                        symbol: "exclamationmark.triangle.fill", actionTitle: "Mở thư mục") {
                    NSWorkspace.shared.activateFileViewerSelecting([rawURL])
                }
            }
        }
    }

    /// `RecordingEdit` ban đầu: thời lượng của asset, kích thước khung theo hướng hiển thị của track video.
    private static func loadEdit(for asset: AVURLAsset) async throws -> RecordingEdit {
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else { throw VideoExportError.nothingToExport }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoExportError.noVideoTrack
        }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let oriented = size.applying(transform)
        return RecordingEdit(sourceDuration: duration.seconds,
                             videoSize: CGSize(width: abs(oriented.width), height: abs(oriented.height)))
    }

    private init(rawURL: URL, prefs: Preferences, asset: AVURLAsset, edit: RecordingEdit) {
        self.rawURL = rawURL
        self.prefs = prefs
        model = RecordingReviewModel(asset: asset, edit: edit, format: prefs.recordingFormat)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.minimumContentSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Xem lại video"
        window.contentMinSize = Self.minimumContentSize
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: RecordingReviewView(model: model))
        // Chỉ ràng buộc cỡ tối thiểu; cỡ cửa sổ do `placeWindow` / người dùng quyết định.
        hosting.sizingOptions = [.minSize]
        window.contentView = hosting
        super.init(window: window)
        window.delegate = self

        model.onFormatChanged = { [weak prefs] format in prefs?.recordingFormat = format }
        model.onSave = { [weak self] in self?.save() }
        model.onCancelExport = { [weak self] in self?.exportTask?.cancel() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) không dùng") }

    private func present() {
        guard let window else { return }
        placeWindow(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        model.start()
    }

    /// Cửa sổ vừa màn hình có chuột, khung xem theo tỉ lệ video (không phóng to quá cỡ điểm thật), lệch dần khi
    /// đã có cửa sổ xem lại khác.
    private func placeWindow(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return window.center() }
        let visible = screen.visibleFrame
        let pixels = model.edit.videoSize
        let points = CGSize(width: max(pixels.width, 1) / screen.backingScaleFactor,
                            height: max(pixels.height, 1) / screen.backingScaleFactor)
        let maxVideo = CGSize(width: visible.width * Self.screenFraction,
                              height: visible.height * Self.screenFraction - Self.chromeHeight)
        let scale = min(1, maxVideo.width / points.width, max(maxVideo.height, 1) / points.height)
        let content = NSSize(
            width: min(visible.width, max(Self.minimumContentSize.width, (points.width * scale).rounded())),
            height: min(visible.height, max(Self.minimumContentSize.height, (points.height * scale).rounded() + Self.chromeHeight)))
        window.setContentSize(content)

        let offset = CGFloat(max(Self.openControllers.count - 1, 0)) * Self.cascadeOffset
        let frame = window.frame
        let origin = NSPoint(x: min(visible.midX - frame.width / 2 + offset, visible.maxX - frame.width),
                             y: max(visible.midY - frame.height / 2 - offset, visible.minY))
        window.setFrameOrigin(origin)
    }

    // MARK: - Phím

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Space phát/dừng · S chia · ⌫ xoá đoạn · Esc thoát crop / bỏ chọn · ⌘Z / ⇧⌘Z hoàn tác/làm lại · ⌘S lưu · ⌘W đóng.
    /// Chỉ xử lý phím của chính cửa sổ này, khi không có sheet và không ô nhập chữ nào đang gõ.
    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil, !model.isExporting,
              !(window.firstResponder is NSText) else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch flags {
        case [.command]:
            switch key {
            case "z": model.undo()
            case "s": save()
            case "w": window.performClose(nil)
            default: return false
            }
        case [.command, .shift]:
            guard key == "z" else { return false }
            model.redo()
        case []:
            if event.keyCode == UInt16(kVK_Space) {
                model.togglePlay()
            } else if event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
                // Giữ phím (lặp) không xoá/chia thêm.
                if !event.isARepeat { model.deleteTarget() }
            } else if key == "s" {
                if !event.isARepeat { model.splitAtPlayhead() }
            } else if event.keyCode == UInt16(kVK_Escape), model.isCropping || model.selectedSegment != nil {
                if model.isCropping { model.isCropping = false } else { model.selectedSegment = nil }
            } else {
                return false
            }
        default:
            return false
        }
        return true
    }

    // MARK: - Lưu

    /// Xuất vào thư mục lưu (tạo nếu thiếu) với sheet tiến độ; xong → toast + đóng cửa sổ + xoá bản thô.
    /// Tên trùng lúc chốt (cửa sổ khác vừa lưu cùng giây) thì bộ xuất tự lưu sang " (2)"… và trả về URL thật.
    private func save() {
        guard model.canSave, exportTask == nil else { return }
        model.pause()
        let folder = prefs.recordingFolderURL
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return showError("Không tạo được thư mục lưu", error)
        }
        let format = model.format
        let url = ScreenshotFileNamer.uniqueURL(in: folder, for: .now, fileExtension: format.fileExtension)
        let (asset, edit) = (model.asset, model.edit)

        model.exportProgress = 0
        model.isExporting = true
        let (progress, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let progressTask = Task { [weak model] in
            for await value in progress { model?.exportProgress = value }
        }
        exportTask = Task { [weak self] in
            let result: Result<URL, Error>
            do {
                result = .success(try await VideoExporter.export(asset: asset, edit: edit, format: format, to: url,
                                                                 ifExists: .keepBoth) { continuation.yield($0) })
            } catch {
                result = .failure(error)
            }
            continuation.finish()
            await progressTask.value
            self?.exportFinished(result)
        }
    }

    /// Đóng sheet tiến độ rồi xử lý kết quả ở vòng run loop sau, khi sheet đã gỡ khỏi cửa sổ.
    private func exportFinished(_ result: Result<URL, Error>) {
        exportTask = nil
        model.isExporting = false
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.handleExportResult(result) }
        }
    }

    private func handleExportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            Self.logger.info("Đã lưu video: \(url.path, privacy: .public)")
            ToastCenter.shared.show("Đã lưu video", symbol: "checkmark.circle.fill", actionTitle: "Mở thư mục") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            finishAndClose()
        case .failure(let error):
            if (error as? VideoExportError) == .cancelled || error is CancellationError { return }
            showError("Không lưu được video", error)
        }
    }

    private func showError(_ title: String, _ error: Error) {
        Self.logger.error("\(title, privacy: .public): \(error.localizedDescription, privacy: .public)")
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - Đóng

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isFinished { return true }
        guard !model.isExporting, sender.attachedSheet == nil else {
            NSSound.beep()
            return false
        }
        confirmDiscard(in: sender)
        return false
    }

    /// "Bỏ video vừa quay?" — Bỏ: đóng cửa sổ và xoá bản thô; Huỷ: giữ cửa sổ.
    private func confirmDiscard(in window: NSWindow) {
        model.pause()
        let alert = NSAlert()
        alert.messageText = "Bỏ video vừa quay?"
        alert.informativeText = "Video chưa được lưu sẽ bị xoá."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Bỏ").hasDestructiveAction = true
        alert.addButton(withTitle: "Huỷ")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.finishAndClose()
        }
    }

    private func finishAndClose() {
        isFinished = true
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        exportTask?.cancel()
        removeKeyMonitor()
        model.teardown()
        // Gỡ cây SwiftUI: huỷ các task của nó (sinh ảnh thu nhỏ của thanh thời gian).
        window?.contentView = nil
        if isFinished { deleteRawFile() }
        Self.openControllers.remove(self)
    }

    private func deleteRawFile() {
        do {
            try FileManager.default.removeItem(at: rawURL)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Self.logger.error("Không xoá được bản thô \(self.rawURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
