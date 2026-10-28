import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("SelectionGeometry")
struct SelectionGeometryTests {
    private let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)

    @Test func rectNormalizesReverseDrag() {
        let r = SelectionGeometry.rect(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 10, y: 20), within: bounds)
        #expect(r == CGRect(x: 10, y: 20, width: 40, height: 40))
    }

    @Test func rectClampsToBounds() {
        let r = SelectionGeometry.rect(from: CGPoint(x: -10, y: -10), to: CGPoint(x: 120, y: 50), within: bounds)
        #expect(r == CGRect(x: 0, y: 0, width: 100, height: 50))
    }

    @Test func tinySelectionIsNotUsable() {
        #expect(SelectionGeometry.isUsable(CGRect(x: 5, y: 5, width: 3, height: 10)) == false)
        #expect(SelectionGeometry.isUsable(CGRect(x: 5, y: 5, width: 4, height: 4)) == true)
        #expect(SelectionGeometry.isUsable(.zero) == false)
    }

    @Test func handleHitTest() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 50)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 10, y: 10), of: rect) == .topLeft)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 60, y: 60), of: rect) == .bottom)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 60, y: 35), of: rect) == nil)
    }

    @Test func resizeBottomRightGrows() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 50)
        let r = SelectionGeometry.resize(rect, handle: .bottomRight, to: CGPoint(x: 150, y: 90), within: bounds.insetBy(dx: -100, dy: -100))
        #expect(r == CGRect(x: 10, y: 10, width: 140, height: 80))
    }

    @Test func resizePastOppositeEdgeFlips() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 50)
        let r = SelectionGeometry.resize(rect, handle: .left, to: CGPoint(x: 130, y: 30), within: CGRect(x: 0, y: 0, width: 300, height: 300))
        #expect(r == CGRect(x: 110, y: 10, width: 20, height: 50))
    }

    @Test func moveStaysInsideBounds() {
        let r = SelectionGeometry.move(CGRect(x: 10, y: 10, width: 40, height: 40), by: CGVector(dx: 100, dy: 0), within: bounds)
        #expect(r == CGRect(x: 60, y: 10, width: 40, height: 40))
    }

    @Test func toolbarGoesBelowThenAboveThenInside() {
        let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 300, height: 36)
        let below = SelectionGeometry.toolbarOrigin(for: CGRect(x: 100, y: 100, width: 400, height: 200), toolbarSize: size, within: b)
        #expect(below == CGPoint(x: 200, y: 308))
        let above = SelectionGeometry.toolbarOrigin(for: CGRect(x: 100, y: 700, width: 400, height: 90), toolbarSize: size, within: b)
        #expect(above.y == 656)
        let inside = SelectionGeometry.toolbarOrigin(for: b, toolbarSize: size, within: b)
        #expect(inside.y == 756)
    }
}
