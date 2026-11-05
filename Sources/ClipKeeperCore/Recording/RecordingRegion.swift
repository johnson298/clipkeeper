import CoreGraphics

/// Hình học bước chuẩn bị quay (⌥⌘7): vùng quay từ cửa sổ, vị trí thanh điều khiển.
/// CG toàn cục: gốc trên-trái màn hình chính, y xuống. Cocoa: gốc dưới-trái màn hình chính, y lên.
public enum RecordingRegion {
    /// Khoảng cách thanh điều khiển tới cạnh trên vùng hiển thị (dưới thanh menu).
    public static let setupBarTopMargin: CGFloat = 12

    /// Chỉ số màn hình (`screenFrames` theo Cocoa) chứa phần lớn cửa sổ `cgFrame` (CG toàn cục); nil nếu không giao màn nào.
    public static func screenIndex(forWindow cgFrame: CGRect, screenFrames: [CGRect], primaryScreenHeight: CGFloat) -> Int? {
        let cocoa = CGRect(x: cgFrame.minX, y: primaryScreenHeight - cgFrame.maxY,
                           width: cgFrame.width, height: cgFrame.height)
        let areas = screenFrames.map { screen -> CGFloat in
            let overlap = screen.intersection(cocoa)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return nil }
        return best
    }

    /// Khung cửa sổ (CG toàn cục) → vùng quay trên màn `screenFrame` (Cocoa): điểm, gốc trên-trái màn đó,
    /// kẹp trong màn. nil nếu cửa sổ không nằm trên màn này.
    public static func localRect(forWindow cgFrame: CGRect, screenFrame: CGRect, primaryScreenHeight: CGFloat) -> CGRect? {
        let local = WindowGeometry.viewRect(forCGFrame: cgFrame, primaryScreenHeight: primaryScreenHeight,
                                            screenFrame: screenFrame)
        let clamped = local.intersection(CGRect(origin: .zero, size: screenFrame.size))
        return clamped.isNull || clamped.isEmpty ? nil : clamped
    }

    /// Thanh điều khiển ở giữa cạnh trên `visibleFrame` (Cocoa); màn hẹp hơn thanh thì bám mép trái.
    public static func setupBarFrame(size: CGSize, visibleFrame: CGRect) -> CGRect {
        let x = max(visibleFrame.minX, visibleFrame.midX - size.width / 2)
        let y = visibleFrame.maxY - setupBarTopMargin - size.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}
