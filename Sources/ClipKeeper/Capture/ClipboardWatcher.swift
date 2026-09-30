import AppKit
import ClipKeeperCore

/// Theo dõi NSPasteboard.general bằng cách so `changeCount` định kỳ (macOS không có notification).
@MainActor
final class ClipboardWatcher {
    static let pollInterval: TimeInterval = 0.3

    private let pasteboard: NSPasteboard
    private let onSnapshot: @MainActor (PasteboardSnapshot) -> Void
    private var lastChangeCount: Int
    private var timer: Timer?

    init(pasteboard: NSPasteboard = .general, onSnapshot: @escaping @MainActor (PasteboardSnapshot) -> Void) {
        self.pasteboard = pasteboard
        self.onSnapshot = onSnapshot
        lastChangeCount = pasteboard.changeCount
    }

    func start() {
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        let raw = RawPasteboard.read(from: pasteboard)
        Task.detached(priority: .userInitiated) {
            let snapshot = raw.makeSnapshot()
            await MainActor.run { [weak self] in self?.onSnapshot(snapshot) }
        }
    }
}

/// Dữ liệu thô đọc nhanh trên main thread; phần chuyển ảnh TIFF → PNG làm ở background.
struct RawPasteboard: Sendable {
    var types: Set<String>
    var string: String?
    var rtf: Data?
    var html: Data?
    var png: Data?
    var tiff: Data?
    var fileURLs: [URL]
    var bundleID: String?
    var appName: String?

    @MainActor
    static func read(from pb: NSPasteboard) -> RawPasteboard {
        let types = Set((pb.types ?? []).map(\.rawValue))
        let fileURLs = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let hasFiles = !fileURLs.isEmpty
        let front = NSWorkspace.shared.frontmostApplication
        return RawPasteboard(
            types: types,
            string: pb.string(forType: .string),
            rtf: pb.data(forType: .rtf),
            html: pb.data(forType: .html),
            png: hasFiles ? nil : pb.data(forType: .png),
            tiff: hasFiles ? nil : pb.data(forType: .tiff),
            fileURLs: fileURLs,
            bundleID: front?.bundleIdentifier,
            appName: front?.localizedName
        )
    }

    func makeSnapshot() -> PasteboardSnapshot {
        var png = self.png
        var size: CGSize?
        if let data = png ?? tiff, let rep = NSBitmapImageRep(data: data) {
            size = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            if png == nil {
                png = rep.representation(using: .png, properties: [:])
            }
        }
        return PasteboardSnapshot(
            types: types, string: string, rtf: rtf, html: html, png: png, imageSize: size,
            fileURLs: fileURLs, sourceBundleID: bundleID, sourceAppName: appName
        )
    }
}
