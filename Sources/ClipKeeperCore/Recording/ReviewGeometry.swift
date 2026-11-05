import CoreGraphics

/// Ánh xạ thời gian bản thô ↔ toạ độ x trên thanh thời gian của cửa sổ xem lại.
/// Thanh có lề `inset` hai bên (chỗ cho tay nắm cắt); vùng thời gian là [inset, inset + width].
public struct TimelineScale: Equatable, Sendable {
    public let duration: Double
    public let width: CGFloat
    public let inset: CGFloat

    public init(duration: Double, totalWidth: CGFloat, inset: CGFloat) {
        self.duration = max(duration, 0)
        self.inset = max(inset, 0)
        self.width = max(totalWidth - 2 * self.inset, 0)
    }

    /// x của mốc `time` (kẹp vào [0, duration]).
    public func x(for time: Double) -> CGFloat {
        guard duration > 0 else { return inset }
        let clamped = min(max(time, 0), duration)
        return inset + CGFloat(clamped / duration) * width
    }

    /// Mốc thời gian tại `x` (kẹp vào [0, duration]).
    public func time(at x: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        let fraction = Double(min(max((x - inset) / width, 0), 1))
        return fraction * duration
    }

    /// Chia vùng thời gian thành ô ảnh rộng khoảng `spacing`; mỗi ô lấy ảnh ở mốc giữa ô.
    public func thumbnailTimes(spacing: CGFloat) -> [Double] {
        guard duration > 0, width > 0, spacing > 0 else { return [] }
        let count = max(1, Int((width / spacing).rounded(.up)))
        return (0..<count).map { (Double($0) + 0.5) / Double(count) * duration }
    }
}

/// Phần của thanh thời gian dưới con trỏ khi bắt đầu kéo.
public enum TimelineHitTarget: Equatable, Sendable {
    case trimStart, trimEnd, playhead, strip
}

extension TimelineScale {
    /// Tay nắm cắt nằm *ngoài* vùng giữ lại (trái `trimStart`, phải `trimEnd`), rộng `handleWidth`, ưu tiên trước
    /// đầu phát; đầu phát bắt trong phạm vi `tolerance`; còn lại là dải ảnh.
    public func hitTarget(at x: CGFloat, playhead: Double, trimStart: Double, trimEnd: Double,
                          handleWidth: CGFloat, tolerance: CGFloat = 5) -> TimelineHitTarget {
        let startX = self.x(for: trimStart)
        let endX = self.x(for: trimEnd)
        let slop: CGFloat = 2
        if x >= startX - handleWidth - slop, x <= startX + slop { return .trimStart }
        if x >= endX - slop, x <= endX + handleWidth + slop { return .trimEnd }
        if abs(x - self.x(for: playhead)) <= tolerance { return .playhead }
        return .strip
    }
}

/// Đổi giữa toạ độ view (gốc trên-trái) và pixel video (gốc trên-trái) khi video hiện trong `videoRect`.
public struct VideoFrameMapping: Equatable, Sendable {
    public let videoRect: CGRect
    public let videoSize: CGSize

    public init(videoRect: CGRect, videoSize: CGSize) {
        self.videoRect = videoRect
        self.videoSize = videoSize
    }

    public var isValid: Bool {
        videoRect.width > 0 && videoRect.height > 0 && videoSize.width > 0 && videoSize.height > 0
    }

    private var scaleX: CGFloat { videoSize.width / videoRect.width }
    private var scaleY: CGFloat { videoSize.height / videoRect.height }

    public func pixelRect(forView rect: CGRect) -> CGRect {
        guard isValid else { return .null }
        return CGRect(x: (rect.minX - videoRect.minX) * scaleX, y: (rect.minY - videoRect.minY) * scaleY,
                      width: rect.width * scaleX, height: rect.height * scaleY)
    }

    public func viewRect(forPixel rect: CGRect) -> CGRect {
        guard isValid else { return .null }
        return CGRect(x: videoRect.minX + rect.minX / scaleX, y: videoRect.minY + rect.minY / scaleY,
                      width: rect.width / scaleX, height: rect.height / scaleY)
    }
}
