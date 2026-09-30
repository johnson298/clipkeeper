import Testing
@testable import ClipKeeperCore

@Suite("PasteStack")
struct PasteStackTests {
    private func stack(_ order: PasteStack<String>.Order, _ items: [String]) -> PasteStack<String> {
        var s = PasteStack<String>(order: order)
        items.forEach { s.push($0) }
        return s
    }

    @Test func fifoPopsInCopyOrder() {
        var s = stack(.fifo, ["A", "B", "C"])
        #expect(s.next() == "A")
        #expect(s.next() == "B")
        #expect(s.next() == "C")
        #expect(s.next() == nil)
    }

    @Test func lifoPopsNewestFirst() {
        var s = stack(.lifo, ["A", "B", "C"])
        #expect(s.next() == "C")
        #expect(s.next() == "B")
        #expect(s.next() == "A")
    }

    @Test func nextOnEmptyIsNil() {
        var s = PasteStack<String>(order: .fifo)
        #expect(s.isEmpty)
        #expect(s.next() == nil)
    }

    @Test func peekDoesNotRemove() {
        let s = stack(.fifo, ["A", "B"])
        #expect(s.peek() == "A")
        #expect(s.peek() == "A")
        #expect(s.count == 2)
    }

    @Test func peekFollowsLifoOrder() {
        #expect(stack(.lifo, ["A", "B"]).peek() == "B")
    }

    @Test func clearEmptiesStack() {
        var s = stack(.fifo, ["A", "B"])
        s.clear()
        #expect(s.isEmpty)
        #expect(s.items.isEmpty)
    }

    @Test func changingOrderAppliesToNextPop() {
        var s = stack(.fifo, ["A", "B", "C"])
        #expect(s.next() == "A")
        s.order = .lifo
        #expect(s.next() == "C")
        #expect(s.count == 1)
    }

    @Test func itemsKeepCopyOrder() {
        #expect(stack(.lifo, ["A", "B"]).items == ["A", "B"])
    }
}
