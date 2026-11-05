import CoreGraphics

/// Định dạng file xuất của bản quay màn hình.
public enum VideoFormat: String, CaseIterable, Codable, Sendable {
    case mp4, mov, gif

    public var title: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }
}

/// Kế hoạch xuất GIF: tốc độ khung và kích thước tối đa.
public enum GifPlan {
    public static let framesPerSecond: Double = 12
    public static let maxSide: CGFloat = 960

    /// Thời điểm (giây, theo video đã sửa) của từng khung: 0, 1/12, 2/12… < duration.
    public static func frameTimes(duration: Double) -> [Double] {
        guard duration > 0 else { return [] }
        let count = Int((duration * framesPerSecond).rounded(.up))
        return (0..<count).map { Double($0) / framesPerSecond }
    }

    /// Thu nhỏ giữ tỉ lệ để cạnh dài <= maxSide; không phóng to; làm tròn pixel.
    public static func outputSize(for size: CGSize) -> CGSize {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return size }
        let scale = maxSide / longest
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

/// Vị trí khung camera tròn đặt trên vùng quay.
public enum CameraBubblePlacement {
    public static let diameter: CGFloat = 180
    public static let margin: CGFloat = 24
    public static let minimumDiameter: CGFloat = 60

    /// Khung tròn ở góc phải dưới của `region` (toạ độ Cocoa, gốc dưới-trái), cách mép `margin`.
    /// Vùng quá nhỏ: đường kính = max(minimumDiameter, 0.4 × cạnh ngắn), vẫn nằm trong vùng nếu được.
    public static func frame(in region: CGRect) -> CGRect {
        let d = min(diameter, max(minimumDiameter, 0.4 * min(region.width, region.height)))
        let x = max(region.minX, region.maxX - margin - d)
        let y = min(region.minY + margin, max(region.minY, region.maxY - d))
        return CGRect(x: x, y: y, width: d, height: d)
    }
}
