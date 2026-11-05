import CoreGraphics

/// Giới hạn khung hình của H.264 (level 5.2): tối đa 4096 px mỗi cạnh và 4096×2304 px mỗi khung.
/// Lớn hơn thì `RecordingWriter` ghi và `VideoExporter` xuất bằng HEVC.
public enum H264Limits {
    public static let maxSide = 4096
    public static let maxPixels = 4096 * 2304

    public static func fits(width: Int, height: Int) -> Bool {
        max(width, height) <= maxSide && width * height <= maxPixels
    }

    /// Kích thước lẻ (crop) được làm tròn lên pixel nguyên.
    public static func fits(_ size: CGSize) -> Bool {
        fits(width: Int(size.width.rounded(.up)), height: Int(size.height.rounded(.up)))
    }
}
