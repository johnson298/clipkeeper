import XCTest
@testable import ClipKeeperCore

final class ScrollHUDPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let size = CGSize(width: 300, height: 40)

    func testPlacesBelowSelectionCentered() {
        let f = ScrollHUDPlacement.frame(selection: CGRect(x: 350, y: 300, width: 300, height: 400), size: size, visible: visible)
        XCTAssertEqual(f, CGRect(x: 350, y: 248, width: 300, height: 40))
    }

    func testFlipsAboveWhenNoRoomBelow() {
        let f = ScrollHUDPlacement.frame(selection: CGRect(x: 350, y: 20, width: 300, height: 400), size: size, visible: visible)
        XCTAssertEqual(f.minY, 432)
    }

    func testOverlapsInsideWhenNoRoomEitherSide() {
        let f = ScrollHUDPlacement.frame(selection: CGRect(x: 0, y: 10, width: 1000, height: 780), size: size, visible: visible)
        XCTAssertEqual(f.minY, 22)
        XCTAssertTrue(visible.contains(f))
    }

    func testClampsHorizontallyInsideVisible() {
        let f = ScrollHUDPlacement.frame(selection: CGRect(x: 900, y: 300, width: 100, height: 100), size: size, visible: visible)
        XCTAssertEqual(f.maxX, 1000)
        let g = ScrollHUDPlacement.frame(selection: CGRect(x: 0, y: 300, width: 50, height: 100), size: size, visible: visible)
        XCTAssertEqual(g.minX, 0)
    }
}
