import CoreGraphics

/// Đổi toạ độ cho bộ chọn cửa sổ (⌥⌘3).
/// CG toàn cục: gốc trên-trái màn hình chính, y xuống. Cocoa: gốc dưới-trái màn hình chính, y lên.
public enum WindowGeometry {
    /// Khung cửa sổ (CG toàn cục) → khung trong view flipped phủ `screenFrame` (Cocoa), gốc trên-trái màn hình đó.
    public static func viewRect(forCGFrame frame: CGRect, primaryScreenHeight: CGFloat, screenFrame: CGRect) -> CGRect {
        let cocoaY = primaryScreenHeight - frame.minY - frame.height
        let localX = frame.minX - screenFrame.minX
        let localYFromBottom = cocoaY - screenFrame.minY
        return CGRect(x: localX, y: screenFrame.height - localYFromBottom - frame.height,
                      width: frame.width, height: frame.height)
    }

    /// Điểm Cocoa (như `NSEvent.mouseLocation`) → điểm CG toàn cục.
    public static func cgPoint(fromCocoa point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Chỉ số khung đầu tiên chứa điểm; `frames` đã xếp từ trên xuống dưới nên đó là cửa sổ trên cùng.
    public static func topmostIndex(at point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }
}
