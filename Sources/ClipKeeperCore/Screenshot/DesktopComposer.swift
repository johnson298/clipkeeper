import CoreGraphics

/// Bố cục mọi màn hình trên một "bàn làm việc" chung: điểm, gốc trên-trái của khung bao mọi màn hình.
public struct DesktopLayout: Equatable, Sendable {
    /// Khung từng màn hình (cùng thứ tự đầu vào) trên bàn làm việc.
    public let frames: [CGRect]
    /// Khung bao, gốc (0, 0).
    public let bounds: CGRect
    /// Khung bao theo toạ độ toàn cục Cocoa (gốc dưới-trái).
    public let globalBounds: CGRect

    /// `screenFrames`: khung `NSScreen.frame` (toàn cục Cocoa, trục y hướng lên).
    public init(screenFrames: [CGRect]) {
        let union = screenFrames.dropFirst().reduce(screenFrames.first ?? .zero) { $0.union($1) }
        globalBounds = union
        bounds = CGRect(origin: .zero, size: union.size)
        frames = screenFrames.map {
            CGRect(x: $0.minX - union.minX, y: union.maxY - $0.maxY, width: $0.width, height: $0.height)
        }
    }

    /// Vùng trên bàn làm việc → khung toàn cục Cocoa.
    public func globalFrame(of rect: CGRect) -> CGRect {
        PinGeometry.globalFrame(of: rect, inScreen: globalBounds)
    }
}

/// Ảnh đóng băng của một màn hình đặt trên bàn làm việc.
public struct DesktopScreenImage: @unchecked Sendable {
    public let image: CGImage
    /// Pixel trên điểm.
    public let scale: CGFloat
    /// Khung màn hình trên bàn làm việc (điểm).
    public let frame: CGRect

    public init(image: CGImage, scale: CGFloat, frame: CGRect) {
        self.image = image
        self.scale = scale
        self.frame = frame
    }
}

/// Cắt vùng chọn có thể vắt qua nhiều màn hình (khác độ nét) thành một ảnh.
public enum DesktopComposer {
    /// Cắt `selection` (điểm, toạ độ bàn làm việc) và vẽ `annotations` (cùng hệ toạ độ), chưa watermark.
    /// Gọn trong một màn: y hệt chụp màn đó. Vắt qua nhiều màn: theo tỉ lệ lớn nhất trong các màn chạm vùng chọn,
    /// phần không thuộc màn nào tô đen.
    public static func compose(screens: [DesktopScreenImage], selection: CGRect, annotations: [Annotation]) -> CGImage? {
        if let screen = screens.first(where: { $0.frame.contains(selection) }) {
            let offset = CGVector(dx: -screen.frame.minX, dy: -screen.frame.minY)
            return ScreenshotComposer.compose(
                source: screen.image, sourceScale: screen.scale, selection: selection.offsetBy(dx: offset.dx, dy: offset.dy),
                annotations: annotations.map { $0.translated(by: offset) }, watermark: nil, watermarkImage: nil)
        }
        let scale = outputScale(screens: screens, selection: selection)
        guard let source = stitch(screens, region: selection, scale: scale) else { return nil }
        let offset = CGVector(dx: -selection.minX, dy: -selection.minY)
        return ScreenshotComposer.compose(
            source: source, sourceScale: scale, selection: CGRect(origin: .zero, size: selection.size),
            annotations: annotations.map { $0.translated(by: offset) }, watermark: nil, watermarkImage: nil)
    }

    /// Pixel/điểm của ảnh `compose` xuất ra: tỉ lệ của màn chứa trọn vùng chọn, không thì lớn nhất trong các màn chạm nó.
    public static func outputScale(screens: [DesktopScreenImage], selection: CGRect) -> CGFloat {
        if let screen = screens.first(where: { $0.frame.contains(selection) }) { return screen.scale }
        return screens.filter { $0.frame.intersects(selection) }.map(\.scale).max() ?? 1
    }

    /// Ảnh của `region` (điểm, toạ độ bàn làm việc) ở `scale` pixel/điểm, nền đen.
    static func stitch(_ screens: [DesktopScreenImage], region: CGRect, scale: CGFloat) -> CGImage? {
        let w = Int((region.width * scale).rounded()), h = Int((region.height * scale).rounded())
        guard w > 0, h > 0, let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        for screen in screens where screen.frame.intersects(region) {
            // Gốc dưới-trái của CGContext: lật trục y theo chiều cao vùng.
            let r = CGRect(x: (screen.frame.minX - region.minX) * scale,
                           y: (region.maxY - screen.frame.maxY) * scale,
                           width: screen.frame.width * scale, height: screen.frame.height * scale)
            ctx.draw(screen.image, in: r)
        }
        return ctx.makeImage()
    }
}

extension Annotation {
    /// Bản sao dời mọi điểm theo `offset`.
    public func translated(by offset: CGVector) -> Annotation {
        var moved = self
        moved.points = points.map { CGPoint(x: $0.x + offset.dx, y: $0.y + offset.dy) }
        return moved
    }
}
