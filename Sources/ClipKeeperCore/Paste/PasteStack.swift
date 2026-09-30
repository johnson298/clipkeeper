/// Hàng đợi Paste Stack: copy nhiều mục rồi paste lần lượt.
/// `items` luôn giữ thứ tự copy; `order` quyết định mục nào ra trước.
public struct PasteStack<Element> {
    public enum Order: String, CaseIterable, Sendable {
        case fifo
        case lifo
    }

    public var order: Order
    public private(set) var items: [Element] = []

    public init(order: Order) {
        self.order = order
    }

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }

    public func peek() -> Element? {
        order == .fifo ? items.first : items.last
    }

    public mutating func push(_ element: Element) {
        items.append(element)
    }

    public mutating func next() -> Element? {
        guard !items.isEmpty else { return nil }
        return order == .fifo ? items.removeFirst() : items.removeLast()
    }

    public mutating func clear() {
        items.removeAll()
    }
}
