import AppKit
import ClipKeeperCore
import os

/// Đưa ảnh chụp ra ngoài: clipboard + lịch sử, file, in, ghép ảnh.
@MainActor
final class ScreenshotOutput {
    private static let grabSoundPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Grab.aif"

    private let store: ClipStore
    private let prefs: Preferences
    private let onHistoryChanged: () -> Void
    /// Ảnh chụp / chữ OCR vừa copy đã vào lịch sử (để Paste Stack gom như một lần copy thường).
    private let onCaptured: (ClipItem) -> Void
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")
    /// TIFF của lần copy ảnh gần nhất, mã hoá khi có app đọc; giữ tới khi pasteboard xong việc với nó.
    private var tiffProvider: LazyTIFFProvider?

    init(
        store: ClipStore, prefs: Preferences,
        onHistoryChanged: @escaping () -> Void, onCaptured: @escaping (ClipItem) -> Void
    ) {
        self.store = store
        self.prefs = prefs
        self.onHistoryChanged = onHistoryChanged
        self.onCaptured = onCaptured
    }

    /// Áp watermark nếu bật.
    func finalize(_ image: CGImage) -> CGImage {
        let settings = prefs.watermark
        guard settings.isEnabled else { return image }
        return ScreenshotComposer.applyWatermark(to: image, settings: settings, logo: Self.watermarkLogo(for: settings))
    }

    /// Logo watermark đọc từ `imagePath` (nil nếu chưa chọn hoặc không đọc được).
    static func watermarkLogo(for settings: WatermarkSettings) -> CGImage? {
        settings.imagePath.flatMap { path in
            NSImage(contentsOfFile: (path as NSString).expandingTildeInPath)?
                .cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    /// Đóng watermark (nếu bật) rồi ghi PNG (+ TIFF lười) vào pasteboard kèm marker, chèn lịch sử nếu không tạm dừng.
    /// Watermark + mã hoá PNG + chèn lịch sử chạy ngoài main actor; chỉ ghi pasteboard trên main.
    /// Trả về false (đã báo toast lỗi) nếu không mã hoá hoặc không ghi được pasteboard; khi đó không chèn lịch sử, không phát âm.
    @discardableResult
    func copy(_ image: CGImage) async -> Bool {
        let settings = prefs.watermark
        let logo = settings.isEnabled ? Self.watermarkLogo(for: settings) : nil
        guard let encoded = await Self.encode(image, watermark: settings, logo: logo) else {
            ToastCenter.shared.show("Không mã hoá được ảnh chụp", symbol: "exclamationmark.triangle.fill")
            return false
        }
        let entry = PasteService.makeMarkedItem()
        entry.setData(encoded.png, forType: .png)
        let provider = LazyTIFFProvider(image: encoded.image) { [weak self] finished in
            if self?.tiffProvider === finished { self?.tiffProvider = nil }
        }
        entry.setDataProvider(provider, forTypes: [.tiff])
        guard writePasteboard(entry) else { return false }
        tiffProvider = provider
        await insertIntoHistory(CapturePolicy.imageClip(png: encoded.png, size: encoded.size))
        playSoundIfNeeded()
        return true
    }

    /// Chữ nhận dạng được (OCR).
    @discardableResult
    func copy(text: String) async -> Bool {
        let entry = PasteService.makeMarkedItem()
        entry.setString(text, forType: .string)
        guard writePasteboard(entry) else { return false }
        await insertIntoHistory(CapturePolicy.textClip(text))
        playSoundIfNeeded()
        return true
    }

    /// Lưu PNG vào thư mục ảnh chụp; trả về URL file hoặc nil nếu lỗi (đã báo toast).
    @discardableResult
    func save(_ image: CGImage) -> URL? {
        let folder = prefs.screenshotFolderURL
        do {
            guard let png = ScreenshotComposer.pngData(image) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = ScreenshotFileNamer.uniqueURL(in: folder, for: .now)
            try png.write(to: url, options: .atomic)
            ToastCenter.shared.show("Đã lưu \(url.lastPathComponent)", symbol: "checkmark.circle.fill", actionTitle: "Mở thư mục") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            return url
        } catch {
            logger.error("Lưu ảnh lỗi: \(error.localizedDescription, privacy: .public)")
            ToastCenter.shared.show("Không lưu được ảnh: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            return nil
        }
    }

    /// In ảnh, vừa khít trang. Hộp thoại in cần app mình active; in xong trả focus lại app trước đó.
    func print(_ image: CGImage) {
        let previous = NSWorkspace.shared.frontmostApplication
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo.shared
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        let paper = info.paperSize
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: paper.width - info.leftMargin - info.rightMargin,
                                             height: paper.height - info.topMargin - info.bottomMargin))
        view.image = nsImage
        view.imageScaling = .scaleProportionallyUpOrDown
        NSApp.activate(ignoringOtherApps: true)
        NSPrintOperation(view: view, printInfo: info).run() // modal: trả về khi hộp thoại in đóng
        if let previous, previous != NSRunningApplication.current {
            previous.activate()
        }
    }

    /// Ghép các ảnh trong lịch sử thành một ảnh mới (nền xử lý ngoài main actor) và chèn vào lịch sử.
    func combine(_ items: [ClipItem], layout: CombineLayout) async -> ClipItem? {
        let urls = items.compactMap { store.imageURL(for: $0) }
        guard urls.count >= 2 else {
            ToastCenter.shared.show("Cần ít nhất 2 ảnh để ghép", symbol: "exclamationmark.triangle.fill")
            return nil
        }
        guard let result = await Self.renderCombined(urls: urls, layout: layout) else {
            ToastCenter.shared.show("Không ghép được ảnh", symbol: "exclamationmark.triangle.fill")
            return nil
        }
        do {
            let item = try store.insert(CapturePolicy.imageClip(png: result.png, size: result.size))
            onHistoryChanged()
            return item
        } catch {
            logger.error("Lưu ảnh ghép lỗi: \(error.localizedDescription, privacy: .public)")
            ToastCenter.shared.show("Không lưu được ảnh ghép: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            return nil
        }
    }

    // MARK: - Nội bộ

    private struct Combined: Sendable {
        let png: Data
        let size: CGSize
    }

    private struct Encoded: @unchecked Sendable {
        /// Ảnh đã đóng watermark (nguồn cho TIFF lười).
        let image: CGImage
        let png: Data
        var size: CGSize { CGSize(width: image.width, height: image.height) }
    }

    /// Watermark + PNG ngoài main actor (ảnh cuộn 20.000 px tốn hàng trăm ms).
    private nonisolated static func encode(_ image: CGImage, watermark: WatermarkSettings, logo: CGImage?) async -> Encoded? {
        await Task.detached(priority: .userInitiated) {
            let marked = watermark.isEnabled
                ? ScreenshotComposer.applyWatermark(to: image, settings: watermark, logo: logo) : image
            return ScreenshotComposer.pngData(marked).map { Encoded(image: marked, png: $0) }
        }.value
    }

    private nonisolated static func renderCombined(urls: [URL], layout: CombineLayout) async -> Combined? {
        await Task.detached(priority: .userInitiated) {
            let images = urls.compactMap { url -> CGImage? in
                guard let data = try? Data(contentsOf: url), let rep = NSBitmapImageRep(data: data) else { return nil }
                return rep.cgImage
            }
            guard images.count >= 2, let merged = ImageCombiner.combine(images, layout: layout),
                  let png = ScreenshotComposer.pngData(merged) else { return nil }
            return Combined(png: png, size: CGSize(width: merged.width, height: merged.height))
        }.value
    }

    private func writePasteboard(_ entry: NSPasteboardItem) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([entry]) else {
            ToastCenter.shared.show("Không ghi được vào clipboard", symbol: "exclamationmark.triangle.fill")
            return false
        }
        return true
    }

    /// Chèn (ghi DB + file ảnh) ngoài main actor; `ClipStore` an toàn đa luồng.
    private func insertIntoHistory(_ clip: CapturedClip) async {
        guard !prefs.isPaused else { return }
        let store = self.store
        do {
            let item = try await Task.detached(priority: .userInitiated) { try store.insert(clip) }.value
            onHistoryChanged()
            onCaptured(item)
        } catch {
            logger.error("Chèn lịch sử lỗi: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func playSoundIfNeeded() {
        guard prefs.playSound else { return }
        let sound = NSSound(contentsOf: URL(fileURLWithPath: Self.grabSoundPath), byReference: true) ?? NSSound(named: "Tink")
        sound?.play()
    }
}

/// Cung cấp TIFF cho pasteboard chỉ khi có app đọc kiểu này: mã hoá TIFF (không nén) một ảnh lớn rất tốn RAM/CPU,
/// còn đa số app (kể cả app chat) đọc PNG. AppKit gọi các hàm này trên main thread.
/// `@unchecked Sendable`: mọi thuộc tính là `let` (CGImage bất biến, callback chạy trên main actor).
private final class LazyTIFFProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let image: CGImage
    private let onFinished: @MainActor (LazyTIFFProvider) -> Void

    init(image: CGImage, onFinished: @escaping @MainActor (LazyTIFFProvider) -> Void) {
        self.image = image
        self.onFinished = onFinished
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation else { return }
        item.setData(tiff, forType: .tiff)
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        MainActor.assumeIsolated { onFinished(self) }
    }
}
