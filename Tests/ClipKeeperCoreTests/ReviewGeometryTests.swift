import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("TimelineScale")
struct TimelineScaleTests {
    private let scale = TimelineScale(duration: 10, totalWidth: 220, inset: 10)

    @Test("x ↔ thời gian theo lề và kẹp hai đầu")
    func mapsTimeAndX() {
        #expect(scale.width == 200)
        #expect(scale.x(for: 0) == 10)
        #expect(scale.x(for: 5) == 110)
        #expect(scale.x(for: 10) == 210)
        #expect(scale.x(for: -3) == 10)
        #expect(scale.x(for: 99) == 210)
        #expect(scale.time(at: 110) == 5)
        #expect(scale.time(at: 0) == 0)
        #expect(scale.time(at: 500) == 10)
    }

    @Test("thời lượng hoặc bề rộng bằng 0 không chia cho 0")
    func degenerateScale() {
        let empty = TimelineScale(duration: 0, totalWidth: 100, inset: 10)
        #expect(empty.x(for: 3) == 10)
        #expect(empty.thumbnailTimes(spacing: 80).isEmpty)
        let narrow = TimelineScale(duration: 10, totalWidth: 10, inset: 10)
        #expect(narrow.width == 0)
        #expect(narrow.time(at: 50) == 0)
    }

    @Test("mốc ảnh thu nhỏ nằm giữa mỗi ô")
    func thumbnailTimesAreTileCentres() {
        let times = scale.thumbnailTimes(spacing: 80)
        #expect(times.count == 3)
        #expect(abs(times[0] - 10.0 / 6) < 1e-9)
        #expect(abs(times[2] - 50.0 / 6) < 1e-9)
    }

    @Test("bắt tay nắm cắt, đầu phát và dải ảnh")
    func hitTesting() {
        func hit(_ x: CGFloat, playhead: Double = 5) -> TimelineHitTarget {
            scale.hitTarget(at: x, playhead: playhead, trimStart: 2, trimEnd: 8, handleWidth: 8)
        }
        // trimStart ở x = 50, trimEnd ở x = 170, đầu phát ở x = 110.
        #expect(hit(45) == .trimStart)
        #expect(hit(51) == .trimStart)
        #expect(hit(175) == .trimEnd)
        #expect(hit(169) == .trimEnd)
        #expect(hit(113) == .playhead)
        #expect(hit(80) == .strip)
        // Tay nắm ưu tiên hơn đầu phát trùng chỗ.
        #expect(hit(50, playhead: 2) == .trimStart)
    }
}

@Suite("VideoFrameMapping")
struct VideoFrameMappingTests {
    private let mapping = VideoFrameMapping(videoRect: CGRect(x: 100, y: 20, width: 960, height: 540),
                                            videoSize: CGSize(width: 1920, height: 1080))

    @Test("view → pixel và ngược lại")
    func convertsBothWays() {
        let view = CGRect(x: 150, y: 70, width: 100, height: 50)
        let pixel = mapping.pixelRect(forView: view)
        #expect(pixel == CGRect(x: 100, y: 100, width: 200, height: 100))
        #expect(mapping.viewRect(forPixel: pixel) == view)
        #expect(mapping.pixelRect(forView: mapping.videoRect) == CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    @Test("khung rỗng thì không đổi được")
    func invalidMapping() {
        let invalid = VideoFrameMapping(videoRect: .zero, videoSize: CGSize(width: 10, height: 10))
        #expect(!invalid.isValid)
        #expect(invalid.pixelRect(forView: CGRect(x: 0, y: 0, width: 1, height: 1)).isNull)
    }
}
