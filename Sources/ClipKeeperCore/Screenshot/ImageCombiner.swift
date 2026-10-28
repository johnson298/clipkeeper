import CoreGraphics
import Foundation

/// Bố cục khi ghép nhiều ảnh thành một.
public enum CombineLayout: String, CaseIterable, Identifiable, Sendable {
    case horizontal, vertical, grid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .horizontal: "Ngang"
        case .vertical: "Dọc"
        case .grid: "Lưới"
        }
    }
}

/// Ghép nhiều ảnh thành một ảnh theo bố cục chọn (nền trắng, khe `gap` giữa các ảnh).
public enum ImageCombiner {
    public static let gap: CGFloat = 12

    /// Tính khung từng ảnh (gốc trên-trái) và kích thước canvas.
    /// - horizontal: co về chiều cao nhỏ nhất; vertical: co về chiều rộng nhỏ nhất.
    /// - grid: cols = ceil(sqrt(n)), ô rộng = chiều rộng nhỏ nhất, hàng cao = ô cao nhất trong hàng, căn trên.
    public static func frames(
        for sizes: [CGSize], layout: CombineLayout, gap: CGFloat = gap
    ) -> (canvas: CGSize, frames: [CGRect]) {
        guard !sizes.isEmpty else { return (.zero, []) }
        switch layout {
        case .horizontal:
            let height = sizes.map(\.height).min() ?? 0
            var x: CGFloat = 0
            let frames = sizes.map { size -> CGRect in
                let width = size.width * height / size.height
                defer { x += width + gap }
                return CGRect(x: x, y: 0, width: width, height: height)
            }
            return (CGSize(width: x - gap, height: height), frames)
        case .vertical:
            let width = sizes.map(\.width).min() ?? 0
            var y: CGFloat = 0
            let frames = sizes.map { size -> CGRect in
                let height = size.height * width / size.width
                defer { y += height + gap }
                return CGRect(x: 0, y: y, width: width, height: height)
            }
            return (CGSize(width: width, height: y - gap), frames)
        case .grid:
            let cols = Int(ceil(Double(sizes.count).squareRoot()))
            let cell = sizes.map(\.width).min() ?? 0
            let heights = sizes.map { $0.height * cell / $0.width }
            var frames: [CGRect] = []
            var y: CGFloat = 0
            for rowStart in stride(from: 0, to: sizes.count, by: cols) {
                let row = rowStart..<min(rowStart + cols, sizes.count)
                for (column, index) in row.enumerated() {
                    frames.append(CGRect(x: CGFloat(column) * (cell + gap), y: y,
                                         width: cell, height: heights[index]))
                }
                y += (row.map { heights[$0] }.max() ?? 0) + gap
            }
            let usedCols = min(cols, sizes.count)
            return (CGSize(width: CGFloat(usedCols) * cell + CGFloat(usedCols - 1) * gap, height: y - gap), frames)
        }
    }

    /// Ghép ảnh trên nền trắng; `nil` nếu không có ảnh hoặc không tạo được bitmap.
    public static func combine(_ images: [CGImage], layout: CombineLayout) -> CGImage? {
        let sizes = images.map { CGSize(width: $0.width, height: $0.height) }
        let (canvas, frames) = Self.frames(for: sizes, layout: layout)
        let width = Int(canvas.width.rounded()), height = Int(canvas.height.rounded())
        guard !images.isEmpty, width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        for (image, frame) in zip(images, frames) {
            // Khung gốc trên-trái → CGContext gốc dưới-trái.
            let flipped = CGRect(x: frame.minX, y: CGFloat(height) - frame.maxY,
                                 width: frame.width, height: frame.height)
            ctx.draw(image, in: flipped)
        }
        return ctx.makeImage()
    }
}
