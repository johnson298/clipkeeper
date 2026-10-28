import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Vị trí watermark trên ảnh xuất.
public enum WatermarkPosition: String, CaseIterable, Codable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight, center

    public var title: String {
        switch self {
        case .topLeft: "Trên trái"
        case .topRight: "Trên phải"
        case .bottomLeft: "Dưới trái"
        case .bottomRight: "Dưới phải"
        case .center: "Giữa"
        }
    }
}

/// Cấu hình watermark (chữ và/hoặc logo).
public struct WatermarkSettings: Codable, Equatable, Sendable {
    public var isEnabled = false
    public var text = ""
    public var imagePath: String?
    public var position: WatermarkPosition = .bottomRight
    public var opacity: Double = 0.5

    public init() {}
}

/// Ghép ảnh xuất: cắt vùng chọn, vẽ chú thích, đóng watermark.
public enum ScreenshotComposer {
    private static let watermarkMargin: CGFloat = 16
    private static let logoGap: CGFloat = 8
    private static let minWatermarkFontSize: CGFloat = 12
    private static let watermarkFontRatio: CGFloat = 0.04
    private static let watermarkLogoRatio: CGFloat = 0.1
    private static let maxFitPasses = 4

    /// Cắt `selection` (điểm, gốc trên-trái) từ `source` (pixel, `sourceScale` pixel/điểm), vẽ nét và watermark (nếu bật).
    /// Kích thước kết quả = round(selection.size × sourceScale). Trả nil nếu vùng chọn không dùng được.
    public static func compose(source: CGImage, sourceScale: CGFloat, selection: CGRect, annotations: [Annotation],
                               watermark: WatermarkSettings?, watermarkImage: CGImage?) -> CGImage? {
        guard SelectionGeometry.isUsable(selection), sourceScale > 0 else { return nil }
        let w = Int((selection.width * sourceScale).rounded()), h = Int((selection.height * sourceScale).rounded())
        guard w > 0, h > 0, let ctx = makeContext(width: w, height: h) else { return nil }

        // Hệ điểm gốc trên-trái của màn hình, vùng chọn nằm ở gốc ảnh xuất.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: sourceScale, y: sourceScale)
        ctx.translateBy(x: -selection.minX, y: -selection.minY)

        let screen = CGRect(x: 0, y: 0, width: CGFloat(source.width) / sourceScale, height: CGFloat(source.height) / sourceScale)
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: 0, y: screen.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(source, in: screen)
        ctx.restoreGState()

        AnnotationRenderer.draw(annotations, in: ctx, source: source, sourceScale: sourceScale)

        guard let composed = ctx.makeImage() else { return nil }
        guard let watermark, watermark.isEnabled else { return composed }
        return applyWatermark(to: composed, settings: watermark, logo: watermarkImage)
    }

    /// Đóng watermark lên `image` (toạ độ pixel của ảnh). Tắt hoặc không có nội dung thì trả nguyên ảnh.
    public static func applyWatermark(to image: CGImage, settings: WatermarkSettings, logo: CGImage?) -> CGImage {
        let text = settings.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let canvas = CGSize(width: image.width, height: image.height)
        guard settings.isEnabled, !text.isEmpty || logo != nil,
              let layout = fittedWatermarkLayout(text: text, logo: logo, canvas: canvas),
              let ctx = makeContext(width: image.width, height: image.height) else { return image }

        ctx.draw(image, in: CGRect(origin: .zero, size: canvas))
        // Chuyển sang gốc trên-trái.
        ctx.translateBy(x: 0, y: canvas.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAlpha(CGFloat(min(max(settings.opacity, 0), 1)))

        let line = layout.line, textBounds = layout.textBounds, logoSize = layout.logoSize
        let gap = layout.gap, content = layout.content
        let frame = watermarkFrame(contentSize: content, canvas: canvas, position: settings.position, margin: watermarkMargin)

        var x = frame.minX
        if let logo {
            let r = CGRect(x: x, y: frame.minY + (content.height - logoSize.height) / 2, width: logoSize.width, height: logoSize.height)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: r.minY + r.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(logo, in: r)
            ctx.restoreGState()
            x += logoSize.width + gap
        }
        if let line {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 2, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.6))
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            // Trục y hướng xuống: baseline = đỉnh hộp chữ + chiều cao trên baseline.
            let top = frame.minY + (content.height - textBounds.height) / 2
            ctx.textPosition = CGPoint(x: x - textBounds.minX, y: top + textBounds.maxY)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        return ctx.makeImage() ?? image
    }

    /// Cỡ chữ / chiều cao logo gốc theo **cạnh ngắn** của ảnh (ảnh cuộn rất cao không làm watermark khổng lồ):
    /// chữ ≈ 4% (tối thiểu 12 px), logo ≈ 10%.
    public static func watermarkBaseSizes(canvas: CGSize) -> (fontSize: CGFloat, logoHeight: CGFloat) {
        let side = min(canvas.width, canvas.height)
        return (max(minWatermarkFontSize, side * watermarkFontRatio), side * watermarkLogoRatio)
    }

    private struct WatermarkLayout {
        let line: CTLine?
        let textBounds: CGRect
        let logoSize: CGSize
        let gap: CGFloat
        var content: CGSize {
            CGSize(width: logoSize.width + gap + textBounds.width, height: max(logoSize.height, textBounds.height))
        }
    }

    /// Bố cục watermark vừa khung canvas trừ lề: quá rộng/cao thì thu nhỏ cả chữ, logo, khoảng cách
    /// (có thể xuống dưới 12 px). Nil nếu canvas nhỏ hơn hai lần lề.
    private static func fittedWatermarkLayout(text: String, logo: CGImage?, canvas: CGSize) -> WatermarkLayout? {
        let available = CGSize(width: canvas.width - 2 * watermarkMargin, height: canvas.height - 2 * watermarkMargin)
        guard available.width > 0, available.height > 0 else { return nil }
        let base = watermarkBaseSizes(canvas: canvas)
        var scale: CGFloat = 1
        var layout = watermarkLayout(text: text, logo: logo, fontSize: base.fontSize, logoHeight: base.logoHeight, gapScale: 1)
        // Bề rộng chữ gần tỉ lệ cỡ chữ nhưng không tuyệt đối (hinting) — lặp vài lượt cho chắc.
        for _ in 0..<maxFitPasses {
            let content = layout.content
            guard content.width > 0, content.height > 0 else { return layout }
            let fit = min(available.width / content.width, available.height / content.height)
            guard fit < 1 else { return layout }
            scale *= fit * 0.98
            layout = watermarkLayout(text: text, logo: logo, fontSize: base.fontSize * scale,
                                     logoHeight: base.logoHeight * scale, gapScale: scale)
        }
        return layout
    }

    private static func watermarkLayout(text: String, logo: CGImage?, fontSize: CGFloat, logoHeight: CGFloat,
                                        gapScale: CGFloat) -> WatermarkLayout {
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil) ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): white,
        ]
        let line = text.isEmpty ? nil : CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let textBounds = line.map { CTLineGetBoundsWithOptions($0, []) } ?? .zero
        let logoSize = logo.map { CGSize(width: logoHeight * CGFloat($0.width) / CGFloat(max($0.height, 1)), height: logoHeight) } ?? .zero
        let gap = (logo != nil && line != nil) ? logoGap * gapScale : 0
        return WatermarkLayout(line: line, textBounds: textBounds, logoSize: logoSize, gap: gap)
    }

    /// Khung watermark trong canvas hệ gốc trên-trái, cách mép `margin`; `.center` căn giữa hai chiều.
    public static func watermarkFrame(contentSize: CGSize, canvas: CGSize, position: WatermarkPosition, margin: CGFloat) -> CGRect {
        let left = margin, right = canvas.width - margin - contentSize.width
        let top = margin, bottom = canvas.height - margin - contentSize.height
        let origin: CGPoint
        switch position {
        case .topLeft: origin = CGPoint(x: left, y: top)
        case .topRight: origin = CGPoint(x: right, y: top)
        case .bottomLeft: origin = CGPoint(x: left, y: bottom)
        case .bottomRight: origin = CGPoint(x: right, y: bottom)
        case .center: origin = CGPoint(x: (canvas.width - contentSize.width) / 2, y: (canvas.height - contentSize.height) / 2)
        }
        return CGRect(origin: origin, size: contentSize)
    }

    /// Mã hoá PNG; nil nếu thất bại.
    public static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    private static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
