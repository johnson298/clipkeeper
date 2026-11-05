import CoreGraphics

/// Tay nắm của vùng chọn: 4 góc và 4 điểm giữa cạnh.
public enum SelectionHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
}

/// Hình học thuần của vùng chọn chụp màn hình.
/// Toạ độ tính bằng point, gốc ở góc trên-trái (flipped), tương đối so với màn hình chứa vùng chọn.
public enum SelectionGeometry {
    /// Kích thước tối thiểu (point) để vùng chọn được coi là hợp lệ.
    public static let minSize: CGFloat = 4

    /// Chuẩn hoá hai điểm kéo thành rect và kẹp trong `bounds`.
    public static func rect(from a: CGPoint, to b: CGPoint, within bounds: CGRect) -> CGRect {
        let p = clamp(a, to: bounds), q = clamp(b, to: bounds)
        return normalized(p, q)
    }

    /// Vùng chọn dùng được khi cả rộng và cao >= `minSize`.
    public static func isUsable(_ rect: CGRect) -> Bool {
        rect.width >= minSize && rect.height >= minSize
    }

    /// Tay nắm tại điểm `p` (trong phạm vi `tolerance`), ưu tiên góc trước cạnh.
    public static func handle(at p: CGPoint, of rect: CGRect, tolerance: CGFloat = 6) -> SelectionHandle? {
        SelectionHandle.allCases.first { h in
            let c = position(of: h, in: rect)
            return abs(p.x - c.x) <= tolerance && abs(p.y - c.y) <= tolerance
        }
    }

    /// Kéo `handle` tới `p`. Cạnh đối diện giữ nguyên; kéo vượt qua nó thì lật và vẫn chuẩn hoá.
    /// Tay nắm cạnh chỉ di chuyển đúng cạnh đó.
    public static func resize(_ rect: CGRect, handle: SelectionHandle, to p: CGPoint, within bounds: CGRect) -> CGRect {
        let q = clamp(p, to: bounds)
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        switch handle {
        case .topLeft: minX = q.x; minY = q.y
        case .top: minY = q.y
        case .topRight: maxX = q.x; minY = q.y
        case .right: maxX = q.x
        case .bottomRight: maxX = q.x; maxY = q.y
        case .bottom: maxY = q.y
        case .bottomLeft: minX = q.x; maxY = q.y
        case .left: minX = q.x
        }
        return normalized(CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: maxY))
    }

    /// Dời vùng chọn theo `delta`, giữ nguyên kích thước và đẩy vào trong `bounds`.
    public static func move(_ rect: CGRect, by delta: CGVector, within bounds: CGRect) -> CGRect {
        let x = min(max(rect.minX + delta.dx, bounds.minX), bounds.maxX - rect.width)
        let y = min(max(rect.minY + delta.dy, bounds.minY), bounds.maxY - rect.height)
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    /// Vị trí thanh công cụ: ưu tiên dưới vùng chọn (căn phải), không đủ chỗ thì lên trên,
    /// không đủ cả hai thì vào trong sát đáy vùng chọn; luôn kẹp trong `bounds`.
    public static func toolbarOrigin(for selection: CGRect, toolbarSize: CGSize, within bounds: CGRect, gap: CGFloat = 8) -> CGPoint {
        let below = selection.maxY + gap
        let above = selection.minY - gap - toolbarSize.height
        let y: CGFloat
        if below + toolbarSize.height <= bounds.maxY {
            y = below
        } else if above >= bounds.minY {
            y = above
        } else {
            y = selection.maxY - gap - toolbarSize.height
        }
        let x = selection.maxX - toolbarSize.width
        return CGPoint(
            x: min(max(x, bounds.minX), max(bounds.minX, bounds.maxX - toolbarSize.width)),
            y: min(max(y, bounds.minY), max(bounds.minY, bounds.maxY - toolbarSize.height))
        )
    }

    private static func clamp(_ p: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    private static func normalized(_ p: CGPoint, _ q: CGPoint) -> CGRect {
        CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
    }

    /// Tâm của tay nắm `handle` trên `r`.
    public static func position(of handle: SelectionHandle, in r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .top: CGPoint(x: r.midX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .right: CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .left: CGPoint(x: r.minX, y: r.midY)
        }
    }
}
