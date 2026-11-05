import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("RecordingRegion")
struct RecordingRegionTests {
    // Chính: 1440x900 gốc (0,0). Phụ: 1920x1080 bên trái, đáy lệch lên 100 (Cocoa: x -1920, y 100).
    private let primaryHeight: CGFloat = 900
    private let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let secondary = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
    private var screens: [CGRect] { [primary, secondary] }

    @Test func windowInsidePrimaryPicksPrimary() {
        let window = CGRect(x: 100, y: 50, width: 400, height: 300)
        #expect(RecordingRegion.screenIndex(forWindow: window, screenFrames: screens, primaryScreenHeight: primaryHeight) == 0)
    }

    @Test func windowMostlyOnSecondaryPicksSecondary() {
        // CG y 0 → Cocoa đáy = 900 - 300 = 600, nằm trong cả hai màn theo chiều dọc; 300 pt bên trái, 100 pt bên phải.
        let window = CGRect(x: -300, y: 0, width: 400, height: 300)
        #expect(RecordingRegion.screenIndex(forWindow: window, screenFrames: screens, primaryScreenHeight: primaryHeight) == 1)
    }

    @Test func windowOffAllScreensHasNoScreen() {
        let window = CGRect(x: 5_000, y: 5_000, width: 400, height: 300)
        #expect(RecordingRegion.screenIndex(forWindow: window, screenFrames: screens, primaryScreenHeight: primaryHeight) == nil)
    }

    @Test func localRectInsideScreenIsUnchanged() {
        let r = RecordingRegion.localRect(forWindow: CGRect(x: 100, y: 50, width: 400, height: 300),
                                          screenFrame: primary, primaryScreenHeight: primaryHeight)
        #expect(r == CGRect(x: 100, y: 50, width: 400, height: 300))
    }

    @Test func localRectIsClampedToScreen() {
        // Tràn trái 300 pt và tràn dưới (CG y 800 + 300 = 1100 > 900) 200 pt.
        let r = RecordingRegion.localRect(forWindow: CGRect(x: -300, y: 800, width: 800, height: 300),
                                          screenFrame: primary, primaryScreenHeight: primaryHeight)
        #expect(r == CGRect(x: 0, y: 800, width: 500, height: 100))
    }

    @Test func localRectOnSecondaryScreen() {
        // Đỉnh màn phụ trong CG = 900 - 1180 = -280; cửa sổ CG y -180 → cách đỉnh 100.
        let r = RecordingRegion.localRect(forWindow: CGRect(x: -1900, y: -180, width: 200, height: 100),
                                          screenFrame: secondary, primaryScreenHeight: primaryHeight)
        #expect(r == CGRect(x: 20, y: 100, width: 200, height: 100))
    }

    @Test func localRectOutsideScreenIsNil() {
        let r = RecordingRegion.localRect(forWindow: CGRect(x: 2_000, y: 50, width: 400, height: 300),
                                          screenFrame: primary, primaryScreenHeight: primaryHeight)
        #expect(r == nil)
    }

    @Test func setupBarSitsTopCenterOfVisibleFrame() {
        let frame = RecordingRegion.setupBarFrame(size: CGSize(width: 600, height: 44),
                                                  visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        #expect(frame == CGRect(x: 420, y: 875 - 12 - 44, width: 600, height: 44))
    }

    @Test func setupBarStaysInsideNarrowScreen() {
        let frame = RecordingRegion.setupBarFrame(size: CGSize(width: 600, height: 44),
                                                  visibleFrame: CGRect(x: 100, y: 0, width: 400, height: 800))
        #expect(frame.minX == 100)
    }
}
