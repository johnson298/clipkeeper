import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// Vẽ các nét chú thích lên CGContext (không phụ thuộc AppKit).
public enum AnnotationRenderer {
    private static let ciContext = CIContext()

    /// ctx đã ở hệ điểm gốc trên-trái của màn hình (người gọi tự translate/scale).
    /// `source` = ảnh đóng băng (pixel, `sourceScale` pixel/điểm) dùng làm nguồn cho blur.
    public static func draw(_ annotations: [Annotation], in ctx: CGContext, source: CGImage?, sourceScale: CGFloat) {
        for a in annotations {
            ctx.saveGState()
            drawOne(a, in: ctx, source: source, sourceScale: sourceScale)
            ctx.restoreGState()
        }
    }

    /// 3 điểm của đầu mũi tên: mũi (tại `to`) và 2 cánh phía sau.
    public static func arrowHead(from: CGPoint, to: CGPoint, width: CGFloat) -> [CGPoint] {
        let length = max(12, width * 4)
        let spread = CGFloat.pi / 7
        let angle = atan2(to.y - from.y, to.x - from.x)
        let left = CGPoint(x: to.x - length * cos(angle - spread), y: to.y - length * sin(angle - spread))
        let right = CGPoint(x: to.x - length * cos(angle + spread), y: to.y - length * sin(angle + spread))
        return [to, left, right]
    }

    /// Cỡ chữ theo độ dày nét: thin 16, medium 22, thick 32.
    public static func fontSize(for width: StrokeWidth) -> CGFloat {
        switch width {
        case .thin: 16
        case .medium: 22
        case .thick: 32
        }
    }

    /// Bán kính counter theo độ dày nét: thin 11, medium 14, thick 18.
    public static func counterRadius(for width: StrokeWidth) -> CGFloat {
        switch width {
        case .thin: 11
        case .medium: 14
        case .thick: 18
        }
    }

    // MARK: - Từng công cụ

    private static func drawOne(_ a: Annotation, in ctx: CGContext, source: CGImage?, sourceScale: CGFloat) {
        guard let first = a.points.first else { return }
        let last = a.points.last ?? first
        let lineWidth = CGFloat(a.width.rawValue)
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch a.tool {
        case .line:
            ctx.move(to: first); ctx.addLine(to: last); ctx.strokePath()
        case .arrow:
            let head = arrowHead(from: first, to: last, width: lineWidth)
            // Thân dừng ở giữa đáy đầu mũi để không nhô ra ngoài mũi nhọn.
            let base = CGPoint(x: (head[1].x + head[2].x) / 2, y: (head[1].y + head[2].y) / 2)
            ctx.setLineCap(.butt)
            ctx.move(to: first); ctx.addLine(to: base); ctx.strokePath()
            ctx.move(to: head[0]); ctx.addLine(to: head[1]); ctx.addLine(to: head[2]); ctx.closePath()
            ctx.fillPath()
        case .rectangle:
            ctx.stroke(a.bounds)
        case .ellipse:
            ctx.strokeEllipse(in: a.bounds)
        case .pen:
            strokePath(a.points, width: lineWidth, color: a.color.cgColor, in: ctx)
        case .highlighter:
            let faded = a.color.cgColor.copy(alpha: a.color.alpha * 0.4) ?? a.color.cgColor
            ctx.setStrokeColor(faded)
            ctx.setLineWidth(lineWidth * 4)
            strokePath(a.points, width: lineWidth * 4, color: faded, in: ctx)
        case .text:
            drawText(a.text, at: first, size: fontSize(for: a.width), color: a.color.cgColor, in: ctx)
        case .blur:
            drawBlur(bounds: a.bounds, in: ctx, source: source, sourceScale: sourceScale)
        case .counter:
            drawCounter(a, center: first, in: ctx)
        }
    }

    private static func strokePath(_ points: [CGPoint], width: CGFloat, color: CGColor, in ctx: CGContext) {
        guard let first = points.first else { return }
        if points.count == 1 {
            // Một điểm: chấm tròn đường kính bằng độ dày nét.
            let r = width / 2
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
            return
        }
        ctx.move(to: first)
        points.dropFirst().forEach { ctx.addLine(to: $0) }
        ctx.strokePath()
    }

    private static func font(size: CGFloat, bold: Bool) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        guard bold, let b = CTFontCreateCopyWithSymbolicTraits(base, size, nil, .boldTrait, .boldTrait) else { return base }
        return b
    }

    private static func line(_ string: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs as [NSAttributedString.Key: Any]))
    }

    /// Chữ nhiều dòng, `origin` là góc trên-trái; ctx gốc trên-trái nên lật text matrix.
    private static func drawText(_ text: String, at origin: CGPoint, size: CGFloat, color: CGColor, in ctx: CGContext) {
        let f = font(size: size, bold: false)
        let lineHeight = size * 1.25
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, s) in text.components(separatedBy: "\n").enumerated() {
            ctx.textPosition = CGPoint(x: origin.x, y: origin.y + CTFontGetAscent(f) + CGFloat(i) * lineHeight)
            CTLineDraw(line(s, font: f, color: color), ctx)
        }
    }

    private static func drawCounter(_ a: Annotation, center: CGPoint, in ctx: CGContext) {
        let r = counterRadius(for: a.width)
        ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        let f = font(size: r * 1.15, bold: true)
        let ctLine = line(String(a.number), font: f, color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        let bounds = CTLineGetBoundsWithOptions(ctLine, [])
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        // Căn giữa theo hộp chữ; trục y hướng xuống nên baseline = tâm + midY của hộp chữ.
        ctx.textPosition = CGPoint(x: center.x - bounds.midX, y: center.y + bounds.midY)
        CTLineDraw(ctLine, ctx)
    }

    private static func drawBlur(bounds: CGRect, in ctx: CGContext, source: CGImage?, sourceScale: CGFloat) {
        guard let source, bounds.width > 0, bounds.height > 0 else { return }
        // Vùng làm mờ tràn ra ngoài ảnh nguồn (vắt qua màn khác): chỉ làm mờ phần nằm trong, không kéo giãn nó.
        let imageRect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let pixelRect = CGRect(x: bounds.minX * sourceScale, y: bounds.minY * sourceScale,
                               width: bounds.width * sourceScale, height: bounds.height * sourceScale)
            .integral.intersection(imageRect)
        guard !pixelRect.isEmpty, let crop = source.cropping(to: pixelRect) else { return }
        let bounds = CGRect(x: pixelRect.minX / sourceScale, y: pixelRect.minY / sourceScale,
                            width: pixelRect.width / sourceScale, height: pixelRect.height / sourceScale)
        let input = CIImage(cgImage: crop)
        let filter = CIFilter(name: "CIPixellate")
        filter?.setValue(input, forKey: kCIInputImageKey)
        filter?.setValue(max(8, 12 * sourceScale), forKey: kCIInputScaleKey)
        filter?.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let output = filter?.outputImage?.cropped(to: input.extent),
              let blurred = ciContext.createCGImage(output, from: input.extent) else { return }
        // ctx gốc trên-trái: lật cục bộ để ảnh không bị ngược.
        ctx.translateBy(x: bounds.minX, y: bounds.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(blurred, in: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height))
    }
}
