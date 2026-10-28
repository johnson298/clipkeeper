import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("AnnotationEditing")
struct AnnotationEditingTests {
    private func start(_ tool: AnnotationTool) -> Annotation {
        Annotation(tool: tool, points: [CGPoint(x: 10, y: 10)])
    }

    @Test func twoPointToolReplacesEndPoint() {
        let a = start(.arrow).extended(to: CGPoint(x: 20, y: 30)).extended(to: CGPoint(x: 50, y: 40))
        #expect(a.points == [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 40)])
    }

    @Test func freehandAppendsAndSkipsNearPoints() {
        let a = start(.pen)
            .extended(to: CGPoint(x: 10.5, y: 10))
            .extended(to: CGPoint(x: 15, y: 10))
            .extended(to: CGPoint(x: 15, y: 10.2))
        #expect(a.points == [CGPoint(x: 10, y: 10), CGPoint(x: 15, y: 10)])
    }

    @Test func clickPlacedToolsIgnoreDrag() {
        #expect(start(.counter).extended(to: CGPoint(x: 90, y: 90)).points == [CGPoint(x: 10, y: 10)])
        #expect(start(.text).extended(to: CGPoint(x: 90, y: 90)).points == [CGPoint(x: 10, y: 10)])
    }

    @Test func clickWithoutDragIsNegligible() {
        #expect(start(.rectangle).extended(to: CGPoint(x: 11, y: 11.5)).isNegligible)
        #expect(start(.pen).isNegligible)
    }

    @Test func thinButLongStrokeIsKept() {
        // Đường ngang: cao 0 nhưng rộng 40 — không phải click.
        #expect(start(.line).extended(to: CGPoint(x: 50, y: 10)).isNegligible == false)
    }

    @Test func textAndCounterAreNeverNegligible() {
        #expect(start(.text).isNegligible == false)
        #expect(start(.counter).isNegligible == false)
    }
}

@Suite("PinGeometry")
struct PinGeometryTests {
    @Test func zoomIsClamped() {
        #expect(PinGeometry.clampZoom(0.1) == 0.25)
        #expect(PinGeometry.clampZoom(9) == 4)
        #expect(PinGeometry.clampZoom(1.5) == 1.5)
    }

    @Test func zoomKeepsAnchorFixed() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 100)
        let anchor = CGPoint(x: 150, y: 125) // 25% / 25% trong khung
        let zoomed = PinGeometry.zoomedFrame(frame, baseSize: CGSize(width: 200, height: 100), zoom: 2, anchor: anchor)
        #expect(zoomed.size == CGSize(width: 400, height: 200))
        #expect(zoomed.minX + 0.25 * zoomed.width == anchor.x)
        #expect(zoomed.minY + 0.25 * zoomed.height == anchor.y)
    }

    @Test func zoomedFrameUsesClampedZoom() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let zoomed = PinGeometry.zoomedFrame(frame, baseSize: frame.size, zoom: 10, anchor: .zero)
        #expect(zoomed == CGRect(x: 0, y: 0, width: 400, height: 400))
    }

    @Test func globalFrameFlipsToCocoaCoordinates() {
        // Màn hình phụ đặt bên phải, cao 900; vùng chọn sát đỉnh màn hình.
        let screen = CGRect(x: 1440, y: 0, width: 1600, height: 900)
        let g = PinGeometry.globalFrame(of: CGRect(x: 10, y: 0, width: 100, height: 50), inScreen: screen)
        #expect(g == CGRect(x: 1450, y: 850, width: 100, height: 50))
    }
}
