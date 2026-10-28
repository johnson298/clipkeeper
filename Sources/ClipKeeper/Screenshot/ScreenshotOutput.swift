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
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")

    init(store: ClipStore, prefs: Preferences, onHistoryChanged: @escaping () -> Void) {
        self.store = store
        self.prefs = prefs
        self.onHistoryChanged = onHistoryChanged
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

    /// Ghi PNG+TIFF vào pasteboard (kèm marker), chèn lịch sử nếu không tạm dừng.
    /// Trả về false (đã báo toast lỗi) nếu không mã hoá hoặc không ghi được pasteboard; khi đó không chèn lịch sử, không phát âm.
    @discardableResult
    func copy(_ image: CGImage) -> Bool {
        guard let png = ScreenshotComposer.pngData(image) else {
            ToastCenter.shared.show("Không mã hoá được ảnh chụp", symbol: "exclamationmark.triangle.fill")
            return false
        }
        let entry = PasteService.makeMarkedItem()
        entry.setData(png, forType: .png)
        if let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation {
            entry.setData(tiff, forType: .tiff)
        }
        guard writePasteboard(entry) else { return false }
        insertIntoHistory(CapturePolicy.imageClip(png: png, size: CGSize(width: image.width, height: image.height)))
        playSoundIfNeeded()
        return true
    }

    /// Chữ nhận dạng được (OCR).
    @discardableResult
    func copy(text: String) -> Bool {
        let entry = PasteService.makeMarkedItem()
        entry.setString(text, forType: .string)
        guard writePasteboard(entry) else { return false }
        insertIntoHistory(CapturePolicy.textClip(text))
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

    /// In ảnh, vừa khít trang.
    func print(_ image: CGImage) {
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
        NSPrintOperation(view: view, printInfo: info).run()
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

    private func insertIntoHistory(_ clip: CapturedClip) {
        guard !prefs.isPaused else { return }
        do {
            try store.insert(clip)
            onHistoryChanged()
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
