import AppKit
import ApplicationServices
import ClipKeeperCore
import os

enum PasteOutcome: Equatable {
    case pasted
    /// Đã đưa vào clipboard nhưng chưa có quyền Accessibility để tự gửi ⌘V.
    case copiedNeedsPermission
    case failed(String)
}

/// Ghi nội dung vào pasteboard (kèm marker của app) và gửi ⌘V tới app đang dùng.
@MainActor
final class PasteService {
    static let pasteDelay: Duration = .milliseconds(50)
    private static let keyCodeV: CGKeyCode = 9
    private static let keyCodeC: CGKeyCode = 8
    private static let ownMarker = NSPasteboard.PasteboardType(CapturePolicy.ownMarkerType)

    private let store: ClipStore
    private let pasteboard: NSPasteboard
    private let logger = Logger(subsystem: "com.clipkeeper", category: "paste")

    init(store: ClipStore, pasteboard: NSPasteboard = .general) {
        self.store = store
        self.pasteboard = pasteboard
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Ghi vào pasteboard rồi (nếu có quyền) gửi ⌘V sau một nhịp ngắn.
    func paste(_ item: ClipItem, mode: PasteMode) async -> PasteOutcome {
        if let error = write(item, mode: mode) {
            return .failed(error)
        }
        if let id = item.id {
            do { try store.markUsed(id: id) } catch {
                logger.error("markUsed lỗi: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard Self.isTrusted else { return .copiedNeedsPermission }
        try? await Task.sleep(for: Self.pasteDelay)
        Self.sendCommandV()
        return .pasted
    }

    /// Ghi mục vào pasteboard. Trả về thông báo lỗi nếu không ghi được.
    @discardableResult
    func write(_ item: ClipItem, mode: PasteMode) -> String? {
        switch mode {
        case .plainText:
            return writeString(item.plainText)
        case let .transformed(transform):
            return writeString(transform.apply(item.plainText).text)
        case .original:
            return writeOriginal(item)
        }
    }

    private func writeOriginal(_ item: ClipItem) -> String? {
        switch item.kind {
        case .text, .url:
            return writeString(item.plainText)
        case .richText:
            let entry = markedItem()
            entry.setString(item.plainText, forType: .string)
            if let data = item.richData, let type = item.richType {
                entry.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return commit([entry])
        case .image:
            guard let url = store.imageURL(for: item), let png = try? Data(contentsOf: url) else {
                return "Không tìm thấy file ảnh của mục này."
            }
            let entry = markedItem()
            entry.setData(png, forType: .png)
            if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation {
                entry.setData(tiff, forType: .tiff)
            }
            return commit([entry])
        case .file:
            let existing = item.filePaths.filter { FileManager.default.fileExists(atPath: $0) }
            guard !existing.isEmpty else { return "File không còn tồn tại." }
            let entries = existing.enumerated().map { index, path -> NSPasteboardItem in
                let entry = index == 0 ? markedItem() : NSPasteboardItem()
                entry.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
                return entry
            }
            return commit(entries)
        }
    }

    private func writeString(_ text: String) -> String? {
        let entry = markedItem()
        entry.setString(text, forType: .string)
        return commit([entry])
    }

    private func markedItem() -> NSPasteboardItem { Self.makeMarkedItem() }

    /// Mục pasteboard mang marker của app (watcher bỏ qua các lần ghi có marker).
    static func makeMarkedItem() -> NSPasteboardItem {
        let entry = NSPasteboardItem()
        entry.setData(Data(), forType: ownMarker)
        return entry
    }

    private func commit(_ entries: [NSPasteboardItem]) -> String? {
        pasteboard.clearContents()
        return pasteboard.writeObjects(entries) ? nil : "Không ghi được vào clipboard."
    }

    static func sendCommandV() {
        sendCommand(keyCodeV)
    }

    static func sendCommandC() {
        sendCommand(keyCodeC)
    }

    private static func sendCommand(_ keyCode: CGKeyCode) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
