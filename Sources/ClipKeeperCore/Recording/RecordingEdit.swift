import CoreGraphics

/// Tốc độ phát của một đoạn trong bản chỉnh sửa.
public enum PlaybackSpeed: Double, CaseIterable, Codable, Sendable {
    case normal = 1, oneAndHalf = 1.5, double = 2, quadruple = 4

    public var title: String {
        switch self {
        case .normal: "1×"
        case .oneAndHalf: "1.5×"
        case .double: "2×"
        case .quadruple: "4×"
        }
    }
}

/// Một đoạn của bản quay thô (giây, theo bản thô).
public struct RecordingSegment: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var isRemoved: Bool
    public var speed: PlaybackSpeed

    public init(start: Double, end: Double, isRemoved: Bool = false, speed: PlaybackSpeed = .normal) {
        self.start = start
        self.end = end
        self.isRemoved = isRemoved
        self.speed = speed
    }
}

/// Một phần giữ lại để xuất: [sourceStart, sourceEnd) phát ở `speed`.
public struct ExportPiece: Equatable, Sendable {
    public let sourceStart: Double
    public let sourceEnd: Double
    public let speed: PlaybackSpeed

    public init(sourceStart: Double, sourceEnd: Double, speed: PlaybackSpeed) {
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
        self.speed = speed
    }

    /// Thời lượng sau khi áp tốc độ.
    public var outputDuration: Double { (sourceEnd - sourceStart) / speed.rawValue }
}

/// Mô hình chỉnh sửa bản quay: chia đoạn, xoá đoạn, đổi tốc độ, cắt đầu/cuối và crop khung hình.
public struct RecordingEdit: Equatable, Sendable {
    /// Ngắn hơn mức này coi như rỗng.
    public static let minimumDuration: Double = 0.1
    public static let minimumCropSide: CGFloat = 16
    /// Khoảng cách tối thiểu từ điểm chia tới ranh giới đoạn.
    private static let minimumSplitGap: Double = 0.05

    public let sourceDuration: Double
    /// Kích thước video, đơn vị pixel.
    public let videoSize: CGSize
    /// Các đoạn liền nhau, phủ [0, sourceDuration].
    public private(set) var segments: [RecordingSegment]
    public private(set) var trimStart: Double
    public private(set) var trimEnd: Double
    /// Vùng crop theo pixel, gốc trên-trái; nil = nguyên khung.
    public private(set) var crop: CGRect?

    public init(sourceDuration: Double, videoSize: CGSize) {
        self.sourceDuration = sourceDuration
        self.videoSize = videoSize
        self.segments = [RecordingSegment(start: 0, end: sourceDuration)]
        self.trimStart = 0
        self.trimEnd = sourceDuration
        self.crop = nil
    }

    // MARK: - Chỉnh sửa

    /// Chia đoạn tại `time`; bỏ qua (false) nếu quá gần ranh giới hoặc ngoài vùng trim.
    @discardableResult
    public mutating func split(at time: Double) -> Bool {
        guard time >= trimStart, time <= trimEnd,
              let index = segmentIndex(at: time) else { return false }
        let segment = segments[index]
        guard time - segment.start >= Self.minimumSplitGap,
              segment.end - time >= Self.minimumSplitGap else { return false }
        var head = segment
        head.end = time
        var tail = segment
        tail.start = time
        segments.replaceSubrange(index...index, with: [head, tail])
        return true
    }

    public mutating func setRemoved(_ isRemoved: Bool, segmentAt index: Int) {
        guard segments.indices.contains(index) else { return }
        segments[index].isRemoved = isRemoved
    }

    public mutating func setSpeed(_ speed: PlaybackSpeed, segmentAt index: Int) {
        guard segments.indices.contains(index) else { return }
        segments[index].speed = speed
    }

    /// Kẹp vào [0, sourceDuration] và giữ `end - start >= minimumDuration`.
    public mutating func setTrim(start: Double, end: Double) {
        let limit = max(sourceDuration, 0)
        var newStart = min(max(start, 0), limit)
        var newEnd = min(max(end, 0), limit)
        if newEnd - newStart < Self.minimumDuration {
            if newStart + Self.minimumDuration <= limit {
                newEnd = newStart + Self.minimumDuration
            } else {
                newEnd = limit
                newStart = max(0, limit - Self.minimumDuration)
            }
        }
        trimStart = newStart
        trimEnd = newEnd
    }

    /// Kẹp vào khung video, làm tròn gốc xuống và cạnh xuống số chẵn;
    /// cạnh quá nhỏ hoặc bằng nguyên khung → nil.
    public mutating func setCrop(_ rect: CGRect?) {
        guard let rect else { crop = nil; return }
        let frame = CGRect(origin: .zero, size: videoSize)
        let clamped = rect.standardized.intersection(frame)
        guard !clamped.isNull else { crop = nil; return }
        let x = clamped.minX.rounded(.down)
        let y = clamped.minY.rounded(.down)
        let width = Self.evenFloor(clamped.width)
        let height = Self.evenFloor(clamped.height)
        guard width >= Self.minimumCropSide, height >= Self.minimumCropSide else { crop = nil; return }
        let result = CGRect(x: x, y: y, width: width, height: height)
        crop = result == frame ? nil : result
    }

    private static func evenFloor(_ value: CGFloat) -> CGFloat {
        (value / 2).rounded(.down) * 2
    }

    // MARK: - Truy vấn

    /// Chỉ số đoạn chứa `time` (đoạn cuối gồm cả điểm cuối).
    public func segmentIndex(at time: Double) -> Int? {
        guard time >= 0, time <= sourceDuration else { return nil }
        if let index = segments.firstIndex(where: { time >= $0.start && time < $0.end }) {
            return index
        }
        return time == segments.last?.end ? segments.count - 1 : nil
    }

    /// Các phần giữ lại: giao của đoạn không bị xoá với [trimStart, trimEnd), theo thứ tự.
    public var pieces: [ExportPiece] {
        segments.compactMap { segment in
            guard !segment.isRemoved else { return nil }
            let start = max(segment.start, trimStart)
            let end = min(segment.end, trimEnd)
            guard end > start else { return nil }
            return ExportPiece(sourceStart: start, sourceEnd: end, speed: segment.speed)
        }
    }

    public var outputDuration: Double {
        pieces.reduce(0) { $0 + $1.outputDuration }
    }

    /// Rỗng khi thời lượng xuất < `minimumDuration` (có dung sai cho sai số số thực).
    public var isEmpty: Bool { outputDuration < Self.minimumDuration - 1e-9 }

    /// Thời điểm trên bản xuất của một mốc trên bản thô; nil nếu mốc bị cắt/xoá.
    public func outputTime(forSource time: Double) -> Double? {
        var accumulated = 0.0
        let all = pieces
        for (index, piece) in all.enumerated() {
            let isLast = index == all.count - 1
            if time >= piece.sourceStart, time < piece.sourceEnd || (isLast && time == piece.sourceEnd) {
                return accumulated + (time - piece.sourceStart) / piece.speed.rawValue
            }
            accumulated += piece.outputDuration
        }
        return nil
    }

    /// Mốc trên bản thô tương ứng với thời điểm trên bản xuất (kẹp vào [0, outputDuration]).
    public func sourceTime(forOutput time: Double) -> Double {
        let all = pieces
        guard let last = all.last else { return trimStart }
        var remaining = max(time, 0)
        for piece in all {
            if remaining < piece.outputDuration {
                return piece.sourceStart + remaining * piece.speed.rawValue
            }
            remaining -= piece.outputDuration
        }
        return last.sourceEnd
    }

    /// Như `outputTime(forSource:)`, nhưng mốc bị cắt/xoá thì về đầu phần giữ lại kế tiếp
    /// (không còn phần nào sau mốc → cuối bản xuất). Dùng để giữ đầu phát khi bản sửa đổi.
    public func nearestOutputTime(forSource time: Double) -> Double {
        if let exact = outputTime(forSource: time) { return exact }
        var accumulated = 0.0
        for piece in pieces {
            if piece.sourceStart >= time { return accumulated }
            accumulated += piece.outputDuration
        }
        return accumulated
    }

    public var outputSize: CGSize { crop?.size ?? videoSize }
}
