import CoreGraphics
import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("ScreenshotComposer")
struct ScreenshotComposerTests {
    @Test("WatermarkPosition có tiêu đề tiếng Việt riêng cho từng vị trí")
    func watermarkPositionTitles() {
        let titles = WatermarkPosition.allCases.map(\.title)
        #expect(titles == ["Trên trái", "Trên phải", "Dưới trái", "Dưới phải", "Giữa"])
    }

    // MARK: - Helpers

    private static let red = RGBAColor(red: 1, green: 0, blue: 0)
    private static let white = RGBAColor(red: 1, green: 1, blue: 1)

    private func makeContext(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    /// Ảnh 200×100 pixel: nửa trái đỏ, nửa phải xanh (dòng 0 = trên cùng).
    private func halfRedBlue() -> CGImage {
        let ctx = makeContext(200, 100)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        return ctx.makeImage()!
    }

    /// Sọc dọc 1px đen/trắng.
    private func stripes() -> CGImage {
        let ctx = makeContext(100, 100)
        for x in 0..<100 {
            let v: CGFloat = x % 2 == 0 ? 0 : 1
            ctx.setFillColor(CGColor(red: v, green: v, blue: v, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: 100))
        }
        return ctx.makeImage()!
    }

    /// Đọc pixel RGBA tại (x, y) gốc trên-trái.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let ctx = makeContext(image.width, image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let bpr = ctx.bytesPerRow
        let o = y * bpr + x * 4
        return [Int(data[o]), Int(data[o + 1]), Int(data[o + 2]), Int(data[o + 3])]
    }

    /// Số pixel gần trắng trong `rect` (gốc trên-trái).
    private func whiteCount(_ image: CGImage, _ rect: CGRect) -> Int {
        var n = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) where pixel(image, x, y)[0...2].allSatisfy({ $0 > 230 }) { n += 1 }
        }
        return n
    }

    private func isColor(_ p: [Int], _ r: Int, _ g: Int, _ b: Int) -> Bool {
        abs(p[0] - r) <= 3 && abs(p[1] - g) <= 3 && abs(p[2] - b) <= 3
    }

    // MARK: - Compose

    @Test func composeCropsSelectionAtPixelScale() throws {
        let out = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 2, selection: CGRect(x: 0, y: 0, width: 50, height: 25),
            annotations: [], watermark: nil, watermarkImage: nil))
        #expect(out.width == 100 && out.height == 50)
        #expect(isColor(pixel(out, 50, 25), 255, 0, 0))
    }

    @Test func composeUsesSourceScaleForOutputSize() throws {
        let out = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: CGRect(x: 100, y: 0, width: 100, height: 100),
            annotations: [], watermark: nil, watermarkImage: nil))
        #expect(out.width == 100 && out.height == 100)
        #expect(isColor(pixel(out, 50, 50), 0, 0, 255))
    }

    @Test func composeRejectsUnusableSelection() {
        let out = ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: CGRect(x: 0, y: 0, width: 2, height: 2),
            annotations: [], watermark: nil, watermarkImage: nil)
        #expect(out == nil)
    }

    @Test func composeDrawsRectangleAnnotation() throws {
        let rect = Annotation(tool: .rectangle, color: Self.white, width: .thick,
                              points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80)])
        let out = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: CGRect(x: 0, y: 0, width: 200, height: 100),
            annotations: [rect], watermark: nil, watermarkImage: nil))
        #expect(isColor(pixel(out, 20, 50), 255, 255, 255))
        #expect(isColor(pixel(out, 50, 50), 255, 0, 0))
    }

    @Test func annotationsOutsideSelectionAreOffsetCorrectly() throws {
        let rect = Annotation(tool: .rectangle, color: Self.white, width: .thick,
                              points: [CGPoint(x: 110, y: 10), CGPoint(x: 150, y: 50)])
        let out = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: CGRect(x: 100, y: 0, width: 100, height: 100),
            annotations: [rect], watermark: nil, watermarkImage: nil))
        #expect(isColor(pixel(out, 10, 30), 255, 255, 255))
    }

    @Test func blurChangesPixels() throws {
        let blur = Annotation(tool: .blur, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)])
        let out = try #require(ScreenshotComposer.compose(
            source: stripes(), sourceScale: 1, selection: CGRect(x: 0, y: 0, width: 100, height: 100),
            annotations: [blur], watermark: nil, watermarkImage: nil))
        #expect(pixel(out, 40, 50) == pixel(out, 41, 50))
    }

    @Test func textAndCounterDrawSomething() throws {
        let text = Annotation(tool: .text, color: Self.white, width: .thick,
                              points: [CGPoint(x: 10, y: 10)], text: "Hi\nYo")
        let counter = Annotation(tool: .counter, points: [CGPoint(x: 150, y: 50)], number: 1)
        let out = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: CGRect(x: 0, y: 0, width: 200, height: 100),
            annotations: [text, counter], watermark: nil, watermarkImage: nil))
        // Counter: viền tròn đỏ trên nền xanh (cách tâm 12pt, trong bán kính 14).
        #expect(isColor(pixel(out, 150, 40), 255, 59, 48))
        // Chữ trắng "Hi" cỡ 32 nằm dưới/phải gốc (10,10), thẳng đứng; không có gì phía trên gốc.
        #expect(whiteCount(out, CGRect(x: 10, y: 10, width: 50, height: 40)) > 20)
        #expect(whiteCount(out, CGRect(x: 0, y: 0, width: 100, height: 8)) == 0)
        // Dòng 2 "Yo" nằm bên dưới dòng 1.
        #expect(whiteCount(out, CGRect(x: 10, y: 50, width: 50, height: 40)) > 20)
        // Số trắng giữa đĩa counter.
        #expect(whiteCount(out, CGRect(x: 144, y: 44, width: 12, height: 12)) > 5)
    }

    // MARK: - Annotation helpers

    @Test func arrowHeadPointsAtTip() {
        let head = AnnotationRenderer.arrowHead(from: .zero, to: CGPoint(x: 100, y: 0), width: 4)
        #expect(head.count == 3)
        #expect(head[0] == CGPoint(x: 100, y: 0))
        #expect(head[1].x < 100 && head[2].x < 100)
        #expect(abs(head[1].y + head[2].y) < 0.0001)
        #expect(head[1].y != head[2].y)
    }

    @Test func fontAndCounterSizes() {
        #expect(AnnotationRenderer.fontSize(for: .thin) == 16)
        #expect(AnnotationRenderer.fontSize(for: .medium) == 22)
        #expect(AnnotationRenderer.fontSize(for: .thick) == 32)
        #expect(AnnotationRenderer.counterRadius(for: .thin) == 11)
        #expect(AnnotationRenderer.counterRadius(for: .medium) == 14)
        #expect(AnnotationRenderer.counterRadius(for: .thick) == 18)
    }

    // MARK: - Watermark

    @Test func watermarkFrameCorners() {
        let content = CGSize(width: 100, height: 20), canvas = CGSize(width: 1000, height: 500)
        #expect(ScreenshotComposer.watermarkFrame(contentSize: content, canvas: canvas, position: .bottomRight, margin: 16)
                == CGRect(x: 884, y: 464, width: 100, height: 20))
        #expect(ScreenshotComposer.watermarkFrame(contentSize: content, canvas: canvas, position: .topLeft, margin: 16)
                == CGRect(x: 16, y: 16, width: 100, height: 20))
        #expect(ScreenshotComposer.watermarkFrame(contentSize: content, canvas: canvas, position: .topRight, margin: 16)
                == CGRect(x: 884, y: 16, width: 100, height: 20))
        #expect(ScreenshotComposer.watermarkFrame(contentSize: content, canvas: canvas, position: .bottomLeft, margin: 16)
                == CGRect(x: 16, y: 464, width: 100, height: 20))
        #expect(ScreenshotComposer.watermarkFrame(contentSize: content, canvas: canvas, position: .center, margin: 16)
                == CGRect(x: 450, y: 240, width: 100, height: 20))
    }

    @Test func watermarkDisabledLeavesImageUntouched() throws {
        var settings = WatermarkSettings()
        settings.isEnabled = false
        settings.text = "ClipKeeper"
        let sel = CGRect(x: 0, y: 0, width: 200, height: 100)
        let plain = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: sel, annotations: [], watermark: nil, watermarkImage: nil))
        let withSettings = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: sel, annotations: [], watermark: settings, watermarkImage: nil))
        #expect(ScreenshotComposer.pngData(plain) == ScreenshotComposer.pngData(withSettings))
    }

    @Test func watermarkEnabledChangesImage() throws {
        var settings = WatermarkSettings()
        settings.isEnabled = true
        settings.text = "ClipKeeper"
        settings.opacity = 1
        let sel = CGRect(x: 0, y: 0, width: 200, height: 100)
        let plain = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: sel, annotations: [], watermark: nil, watermarkImage: nil))
        let marked = try #require(ScreenshotComposer.compose(
            source: halfRedBlue(), sourceScale: 1, selection: sel, annotations: [], watermark: settings, watermarkImage: nil))
        #expect(ScreenshotComposer.pngData(plain) != ScreenshotComposer.pngData(marked))
    }

    @Test func watermarkSizesFollowShortestSide() {
        // Chữ ≈ 4%, logo ≈ 10% cạnh ngắn; chữ tối thiểu 12 px.
        let tall = ScreenshotComposer.watermarkBaseSizes(canvas: CGSize(width: 400, height: 20_000))
        #expect(tall.fontSize == 16 && tall.logoHeight == 40)
        let strip = ScreenshotComposer.watermarkBaseSizes(canvas: CGSize(width: 4_000, height: 100))
        #expect(strip.fontSize == 12 && strip.logoHeight == 10)
        let normal = ScreenshotComposer.watermarkBaseSizes(canvas: CGSize(width: 1_000, height: 500))
        #expect(normal.fontSize == 20 && normal.logoHeight == 50)
    }

    /// Ảnh đen `w`×`h`.
    private func black(_ w: Int, _ h: Int) -> CGImage {
        let ctx = makeContext(w, h)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// Khung bao các pixel sáng (chữ watermark trắng), gốc trên-trái; nil nếu không có.
    private func brightBounds(_ image: CGImage) -> CGRect? {
        let ctx = makeContext(image.width, image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<image.height {
            for x in 0..<image.width where data[y * ctx.bytesPerRow + x * 4] > 128 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    private func textWatermark(_ text: String) -> WatermarkSettings {
        var settings = WatermarkSettings()
        settings.isEnabled = true
        settings.text = text
        settings.opacity = 1
        return settings
    }

    @Test func tallScrollCaptureGetsSmallWatermarkInsideCanvas() throws {
        // Ảnh cuộn rất cao: cỡ chữ theo cạnh ngắn (200 → 12 px), không phải chiều cao (4000 → 160 px).
        let out = ScreenshotComposer.applyWatermark(to: black(200, 4_000), settings: textWatermark("ClipKeeper"), logo: nil)
        let box = try #require(brightBounds(out))
        #expect(box.height < 20)
        #expect(box.minX >= 15 && box.maxX <= 185)
        #expect(box.maxY <= 4_000 - 15)
    }

    @Test func wideStripShrinksWatermarkToFit() throws {
        // Dải thấp và hẹp, chữ dài: thu nhỏ để không tràn quá lề trái/phải.
        let out = ScreenshotComposer.applyWatermark(
            to: black(160, 60), settings: textWatermark("© ClipKeeper — watermark dài"), logo: nil)
        let box = try #require(brightBounds(out))
        #expect(box.minX >= 15 && box.maxX <= 145)
        #expect(box.minY >= 0 && box.maxY <= 60)
    }

    // MARK: - File namer

    @Test func fileNameFormat() throws {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 10; comps.day = 28; comps.hour = 14; comps.minute = 3; comps.second = 22
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let date = try #require(cal.date(from: comps))
        #expect(ScreenshotFileNamer.fileName(for: date, timeZone: cal.timeZone) == "ClipKeeper 2026-10-28 at 14.03.22.png")
    }

    @Test func uniqueURLAppendsCounter() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = ScreenshotFileNamer.uniqueURL(in: folder, for: date)
        #expect(!first.lastPathComponent.contains("("))
        try Data().write(to: first)
        let second = ScreenshotFileNamer.uniqueURL(in: folder, for: date)
        #expect(second.lastPathComponent.hasSuffix(" (2).png"))
        try Data().write(to: second)
        #expect(ScreenshotFileNamer.uniqueURL(in: folder, for: date).lastPathComponent.hasSuffix(" (3).png"))
    }

    @Test func videoFileNameUsesExtension() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let png = ScreenshotFileNamer.fileName(for: date, timeZone: utc)
        let mp4 = ScreenshotFileNamer.fileName(for: date, timeZone: utc, fileExtension: "mp4")
        #expect(mp4.hasSuffix(".mp4"))
        #expect(mp4.dropLast(4) == png.dropLast(4))
    }

    @Test func uniqueURLAddsCounterPerExtension() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Data().write(to: ScreenshotFileNamer.uniqueURL(in: folder, for: date))
        let mp4 = ScreenshotFileNamer.uniqueURL(in: folder, for: date, fileExtension: "mp4")
        #expect(!mp4.lastPathComponent.contains("("))
        try Data().write(to: mp4)
        let second = ScreenshotFileNamer.uniqueURL(in: folder, for: date, fileExtension: "mp4")
        #expect(second.lastPathComponent.hasSuffix(" (2).mp4"))
    }

    // MARK: - CapturePolicy

    @Test func imageClipHashMatchesCopiedImage() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let size = CGSize(width: 10, height: 20)
        let clip = CapturePolicy.imageClip(png: png, size: size)
        let snap = PasteboardSnapshot(types: [PasteboardTypes.png], png: png, imageSize: size)
        let decision = CapturePolicy.evaluate(snap, settings: CaptureSettings(isPaused: false, ignoredBundleIDs: []))
        guard case .capture(let copied) = decision else { Issue.record("expected capture"); return }
        #expect(clip.contentHash == copied.contentHash)
        #expect(clip.kind == .image)
        #expect(clip.png == png)
        #expect(clip.imageSize == size)
        #expect(clip.sourceAppName == "ClipKeeper")
    }
}
