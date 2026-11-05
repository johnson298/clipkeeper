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

    @Test func cameraBubbleKeepsPositionInsideRegion() {
        let region = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let moved = CGRect(x: 100, y: 500, width: 180, height: 180)
        #expect(CameraBubblePlacement.frame(keeping: moved, in: region) == moved)
    }

    @Test func cameraBubbleSnapsIntoRegionWhenOutside() {
        let region = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let outside = CGRect(x: 1200, y: 24, width: 180, height: 180)
        #expect(CameraBubblePlacement.frame(keeping: outside, in: region) == CameraBubblePlacement.frame(in: region))
        let straddling = CGRect(x: 900, y: 24, width: 180, height: 180)
        #expect(CameraBubblePlacement.frame(keeping: straddling, in: region) == CameraBubblePlacement.frame(in: region))
    }

    @Test func cameraBubbleShrinksAroundCenterForSmallRegion() {
        // Vùng nhỏ → đường kính 60, giữ tâm nếu khung thu nhỏ vẫn nằm trong vùng.
        let region = CGRect(x: 0, y: 0, width: 200, height: 150)
        let current = CGRect(x: 10, y: 10, width: 180, height: 180)
        #expect(CameraBubblePlacement.frame(keeping: current, in: region) == CGRect(x: 70, y: 70, width: 60, height: 60))
    }

    @Test(arguments: RecordingAudioMode.allCases)
    func audioModeRoundTrips(mode: RecordingAudioMode) {
        #expect(RecordingAudioMode(systemAudio: mode.includesSystemAudio, microphone: mode.includesMicrophone) == mode)
    }

    @Test func audioModeFlags() {
        #expect(RecordingAudioMode(systemAudio: true, microphone: true) == .systemAndMicrophone)
        #expect(RecordingAudioMode(systemAudio: true, microphone: false) == .system)
        #expect(RecordingAudioMode(systemAudio: false, microphone: true) == .microphone)
        #expect(RecordingAudioMode(systemAudio: false, microphone: false) == .none)
    }

    @Test func savedDeviceFallsBackToDefaultWhenUnplugged() {
        #expect(MediaDeviceChoice.resolve(saved: "usb-mic", available: ["built-in", "usb-mic"]) == "usb-mic")
        #expect(MediaDeviceChoice.resolve(saved: "airpods", available: ["built-in"]) == nil)
        #expect(MediaDeviceChoice.resolve(saved: nil, available: ["built-in"]) == nil)
    }
}
