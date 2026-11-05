import CoreGraphics
import Testing
@testable import ClipKeeperCore

@Suite("RecordingLayout")
struct RecordingLayoutTests {
    @Test func videoFormatTitles() {
        #expect(VideoFormat.allCases.map(\.title) == ["MP4", "MOV", "GIF"])
        #expect(VideoFormat.allCases.map(\.fileExtension) == ["mp4", "mov", "gif"])
    }

    @Test func gifFrameTimes() {
        let times = GifPlan.frameTimes(duration: 1)
        #expect(times.count == 12)
        #expect(times.first == 0)
        #expect((times.last ?? 1) < 1)
        #expect(GifPlan.frameTimes(duration: 0).isEmpty)
    }

    @Test func gifOutputSize() {
        #expect(GifPlan.outputSize(for: CGSize(width: 1920, height: 1080)) == CGSize(width: 960, height: 540))
        #expect(GifPlan.outputSize(for: CGSize(width: 400, height: 300)) == CGSize(width: 400, height: 300))
        #expect(GifPlan.outputSize(for: CGSize(width: 1080, height: 1920)) == CGSize(width: 540, height: 960))
        #expect(GifPlan.outputSize(for: CGSize(width: 10_000, height: 1)) == CGSize(width: 960, height: 1))
    }

    @Test func cameraBubbleBottomRight() {
        let frame = CameraBubblePlacement.frame(in: CGRect(x: 0, y: 0, width: 1000, height: 800))
        #expect(frame == CGRect(x: 796, y: 24, width: 180, height: 180))
    }

    @Test func cameraBubbleShrinksInSmallRegion() {
        let region = CGRect(x: 100, y: 100, width: 200, height: 150)
        let frame = CameraBubblePlacement.frame(in: region)
        #expect(frame.width == 60)
        #expect(frame.height == 60)
        #expect(region.contains(frame))
    }
}
