import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("AnnotationDocument")
struct AnnotationDocumentTests {
    private func shape(_ x: CGFloat) -> Annotation {
        Annotation(tool: .line, points: [CGPoint(x: x, y: 0), CGPoint(x: x + 1, y: 1)])
    }

    private func counter(_ n: Int) -> Annotation {
        Annotation(tool: .counter, points: [CGPoint(x: 5, y: 5)], number: n)
    }

    @Test func undoRedoRoundTrip() {
        var doc = AnnotationDocument()
        let a = shape(1), b = shape(2)
        doc.add(a); doc.add(b)
        doc.undo()
        #expect(doc.annotations == [a])
        #expect(doc.canRedo)
        doc.redo()
        #expect(doc.annotations == [a, b])
        #expect(doc.canRedo == false)
    }

    @Test func addAfterUndoClearsRedo() {
        var doc = AnnotationDocument()
        let a = shape(1), b = shape(2), c = shape(3)
        doc.add(a); doc.add(b)
        doc.undo()
        doc.add(c)
        #expect(doc.annotations == [a, c])
        #expect(doc.canRedo == false)
    }

    @Test func counterNumbersContinueFromMax() {
        var doc = AnnotationDocument()
        #expect(doc.nextCounterNumber == 1)
        doc.add(counter(1)); doc.add(counter(2))
        #expect(doc.nextCounterNumber == 3)
        doc.undo()
        #expect(doc.nextCounterNumber == 2)
    }

    @Test func paletteStartsWithRed() {
        #expect(RGBAColor.palette.count == 8)
        #expect(RGBAColor.palette[0] == RGBAColor(red: 1, green: 0.23, blue: 0.19, alpha: 1))
    }

    @Test func boundsEnclosePoints() {
        let a = Annotation(tool: .rectangle, points: [CGPoint(x: 30, y: 40), CGPoint(x: 10, y: 5)])
        #expect(a.bounds == CGRect(x: 10, y: 5, width: 20, height: 35))
    }
}
