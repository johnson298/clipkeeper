import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("WindowGeometry")
struct WindowGeometryTests {
    // Chính: 1440x900 gốc (0,0). Phụ: 1920x1080 nằm bên trái, đáy lệch lên 100 (Cocoa: x -1920, y 100).
    private let primaryHeight: CGFloat = 900
    private let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let secondary = CGRect(x: -1920, y: 100, width: 1920, height: 1080)

    @Test func primaryScreenRectIsRelativeTopLeft() {
        let r = WindowGeometry.viewRect(forCGFrame: CGRect(x: 100, y: 50, width: 400, height: 300),
                                        primaryScreenHeight: primaryHeight, screenFrame: primary)
        #expect(r == CGRect(x: 100, y: 50, width: 400, height: 300))
    }

    @Test func secondaryScreenWithNegativeOriginRect() {
        // CG: cửa sổ ở x -1800, y -500 (cao hơn đỉnh màn phụ), 400x300 → Cocoa y = 900 + 500 - 300 = 1100.
        let r = WindowGeometry.viewRect(forCGFrame: CGRect(x: -1800, y: -500, width: 400, height: 300),
                                        primaryScreenHeight: primaryHeight, screenFrame: secondary)
        // maxY phụ = 1180; đỉnh cửa sổ Cocoa = 1400; view y = 1180 - 1400 = -220.
        #expect(r == CGRect(x: 120, y: -220, width: 400, height: 300))
    }

    @Test func secondaryScreenWindowInsideScreen() {
        // Đỉnh phụ trong CG = 900 - 1180 = -280. Cửa sổ ở CG y = -180 → cách đỉnh màn phụ 100.
        let r = WindowGeometry.viewRect(forCGFrame: CGRect(x: -1900, y: -180, width: 200, height: 100),
                                        primaryScreenHeight: primaryHeight, screenFrame: secondary)
        #expect(r == CGRect(x: 20, y: 100, width: 200, height: 100))
    }

    @Test func cgPointConvertsFromCocoaMouse() {
        #expect(WindowGeometry.cgPoint(fromCocoa: CGPoint(x: 10, y: 880), primaryScreenHeight: primaryHeight)
                == CGPoint(x: 10, y: 20))
        #expect(WindowGeometry.cgPoint(fromCocoa: CGPoint(x: -5, y: 1000), primaryScreenHeight: primaryHeight)
                == CGPoint(x: -5, y: -100))
    }

    @Test func topmostIsFirstContainingFrame() {
        let frames = [CGRect(x: 0, y: 0, width: 50, height: 50),
                      CGRect(x: 0, y: 0, width: 200, height: 200),
                      CGRect(x: 0, y: 0, width: 400, height: 400)]
        #expect(WindowGeometry.topmostIndex(at: CGPoint(x: 10, y: 10), in: frames) == 0)
        #expect(WindowGeometry.topmostIndex(at: CGPoint(x: 100, y: 100), in: frames) == 1)
        #expect(WindowGeometry.topmostIndex(at: CGPoint(x: 300, y: 300), in: frames) == 2)
        #expect(WindowGeometry.topmostIndex(at: CGPoint(x: 500, y: 500), in: frames) == nil)
    }
}
