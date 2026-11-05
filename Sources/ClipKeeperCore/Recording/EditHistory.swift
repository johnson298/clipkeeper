/// Lịch sử hoàn tác dạng ảnh chụp giá trị: mỗi lần `record` lưu giá trị cũ để `undo` quay lại.
///
/// Giá trị mới bằng giá trị hiện tại thì không ghi (thao tác không đổi gì không chiếm một bước hoàn tác).
/// Ghi giá trị mới xoá nhánh làm lại. Giữ tối đa `limit` bước hoàn tác, bỏ bước cũ nhất khi vượt.
public struct EditHistory<Value: Equatable> {
    public static var defaultLimit: Int { 200 }

    public private(set) var current: Value
    public let limit: Int
    private var undoStack: [Value] = []
    private var redoStack: [Value] = []

    public init(_ initial: Value, limit: Int = Self.defaultLimit) {
        self.current = initial
        self.limit = max(1, limit)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Đặt `value` làm giá trị hiện tại; trả false (không ghi) nếu không đổi gì.
    @discardableResult
    public mutating func record(_ value: Value) -> Bool {
        guard value != current else { return false }
        undoStack.append(current)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
        current = value
        return true
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(current)
        current = previous
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(current)
        current = next
        return true
    }
}
