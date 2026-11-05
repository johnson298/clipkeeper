import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("H264Limits")
struct H264LimitsTests {
    @Test("khung trong giới hạn level 5.2 thì vừa H.264",
          arguments: [(1920, 1080), (3840, 2160), (4096, 2304), (2304, 4096), (4096, 1200), (2, 2)])
    func fitsWithinLimits(width: Int, height: Int) {
        #expect(H264Limits.fits(width: width, height: height))
    }

    @Test("quá cạnh 4096 px hoặc quá 4096×2304 px mỗi khung thì không vừa",
          arguments: [(5120, 2880), (4098, 2), (2, 4098), (4096, 2400), (3456, 2234 * 2), (6016, 3384)])
    func exceedsLimits(width: Int, height: Int) {
        #expect(!H264Limits.fits(width: width, height: height))
    }

    @Test("kích thước lẻ được làm tròn lên trước khi so")
    func fractionalSizeRoundsUp() {
        #expect(H264Limits.fits(CGSize(width: 4096, height: 2304)))
        #expect(!H264Limits.fits(CGSize(width: 4096.5, height: 100)))
        #expect(!H264Limits.fits(CGSize(width: 5120, height: 2880)))
    }
}
