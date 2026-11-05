/// Đồng hồ trừ các khoảng tạm dừng khi quay: mốc thời gian của mẫu được quy về
/// thời gian đã quay thật, mẫu rơi vào lúc đang dừng bị loại (trả về `nil`).
public struct RecordingClock: Sendable {
    private struct Interval: Sendable {
        var start: Double
        var end: Double?
    }

    private var intervals: [Interval] = []

    public init() {}

    public var isPaused: Bool { intervals.last?.end == nil && !intervals.isEmpty }

    public mutating func pause(at time: Double) {
        guard !isPaused else { return }
        intervals.append(Interval(start: time, end: nil))
    }

    public mutating func resume(at time: Double) {
        guard isPaused else { return }
        intervals[intervals.count - 1].end = max(time, intervals[intervals.count - 1].start)
    }

    /// Mốc thời gian mẫu sau khi trừ mọi khoảng tạm dừng trước nó; nil nếu mẫu rơi vào lúc đang dừng.
    public func adjusted(_ time: Double) -> Double? {
        var removed = 0.0
        for interval in intervals {
            if time < interval.start { break }
            guard let end = interval.end else { return nil }
            if time < end { return nil }
            removed += end - interval.start
        }
        return time - removed
    }

    /// Thời gian đã quay thật (trừ tạm dừng) tính từ `start` tới `now`.
    public func elapsed(from start: Double, to now: Double) -> Double {
        var total = now - start
        for interval in intervals {
            let lower = max(interval.start, start)
            let upper = min(interval.end ?? now, now)
            if upper > lower { total -= upper - lower }
        }
        return max(0, total)
    }
}
