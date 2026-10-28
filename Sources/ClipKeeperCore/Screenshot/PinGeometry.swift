import CoreGraphics

/// Hình học cửa sổ ảnh ghim (toạ độ màn hình Cocoa, gốc dưới-trái).
public enum PinGeometry {
    /// Phạm vi phóng: 25%–400% kích thước gốc.
    public static let zoomRange: ClosedRange<CGFloat> = 0.25...4

    public static func clampZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
    }

    /// Khung mới khi phóng tới `zoom` (đã kẹp) quanh `anchor`: điểm ảnh dưới `anchor` đứng yên.
    public static func zoomedFrame(_ frame: CGRect, baseSize: CGSize, zoom: CGFloat, anchor: CGPoint) -> CGRect {
        let z = clampZoom(zoom)
        let size = CGSize(width: baseSize.width * z, height: baseSize.height * z)
        guard frame.width > 0, frame.height > 0 else { return CGRect(origin: frame.origin, size: size) }
        let rx = (anchor.x - frame.minX) / frame.width
        let ry = (anchor.y - frame.minY) / frame.height
        return CGRect(x: anchor.x - rx * size.width, y: anchor.y - ry * size.height, width: size.width, height: size.height)
    }

    /// Đổi vùng chọn (điểm, gốc trên-trái, tương đối màn hình) sang khung toàn cục Cocoa (gốc dưới-trái).
    public static func globalFrame(of selection: CGRect, inScreen screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX + selection.minX, y: screenFrame.maxY - selection.maxY,
               width: selection.width, height: selection.height)
    }
}
