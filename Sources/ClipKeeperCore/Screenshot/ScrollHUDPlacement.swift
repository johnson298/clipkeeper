import CoreGraphics

/// Vị trí HUD chụp cuộn (toạ độ màn hình Cocoa, gốc dưới-trái).
public enum ScrollHUDPlacement {
    /// Đặt ngay dưới `selection` (cách `gap`); hết chỗ thì lật lên trên; vẫn không vừa thì đặt chồng
    /// lên sát đáy vùng chọn. Luôn nằm gọn trong `visible`.
    public static func frame(selection: CGRect, size: CGSize, visible: CGRect, gap: CGFloat = 12) -> CGRect {
        var y = selection.minY - gap - size.height
        if y < visible.minY {
            let above = selection.maxY + gap
            y = above + size.height <= visible.maxY ? above : selection.minY + gap
        }
        let x = selection.midX - size.width / 2
        let clampedX = min(max(x, visible.minX), max(visible.minX, visible.maxX - size.width))
        let clampedY = min(max(y, visible.minY), max(visible.minY, visible.maxY - size.height))
        return CGRect(x: clampedX, y: clampedY, width: size.width, height: size.height)
    }
}
