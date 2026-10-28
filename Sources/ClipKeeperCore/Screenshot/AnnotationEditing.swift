import CoreGraphics

extension AnnotationTool {
    /// Công cụ đặt bằng một click (không cần kéo).
    public var isClickPlaced: Bool { self == .text || self == .counter }
    /// Công cụ vẽ tự do: giữ cả đường đi của chuột.
    public var isFreehand: Bool { self == .pen || self == .highlighter }
}

extension Annotation {
    /// Nét kéo có khung bao nhỏ hơn ngưỡng này (cả hai chiều) được coi là click và bị bỏ.
    public static let minimumExtent: CGFloat = 2
    /// Khoảng cách tối thiểu giữa hai điểm liên tiếp của nét tự do (bỏ điểm trùng/quá sát).
    public static let freehandSpacing: CGFloat = 1

    /// Nét quá nhỏ (click không kéo) — bỏ khi thả chuột. Không áp dụng cho chữ và đánh số.
    public var isNegligible: Bool {
        guard !tool.isClickPlaced else { return false }
        let b = bounds
        return b.width < Self.minimumExtent && b.height < Self.minimumExtent
    }

    /// Bản sao khi chuột kéo tới `p`: nét tự do nối thêm điểm (bỏ điểm quá sát điểm cuối),
    /// nét hai điểm thay điểm cuối, chữ/đánh số giữ nguyên.
    public func extended(to p: CGPoint) -> Annotation {
        var copy = self
        if tool.isClickPlaced { return self }
        if tool.isFreehand {
            if let last = points.last, hypot(p.x - last.x, p.y - last.y) < Self.freehandSpacing { return self }
            copy.points.append(p)
        } else {
            copy.points = [points.first ?? p, p]
        }
        return copy
    }
}
