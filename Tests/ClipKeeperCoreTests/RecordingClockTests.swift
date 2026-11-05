import Testing
@testable import ClipKeeperCore

@Suite("RecordingClock")
struct RecordingClockTests {
    @Test("không tạm dừng thì giữ nguyên mốc thời gian")
    func noPauseKeepsTimes() {
        let clock = RecordingClock()
        #expect(clock.adjusted(3) == 3)
        #expect(clock.elapsed(from: 0, to: 5) == 5)
    }

    @Test("khoảng tạm dừng bị loại khỏi mốc thời gian")
    func pausedIntervalIsRemoved() {
        var clock = RecordingClock()
        clock.pause(at: 2)
        clock.resume(at: 5)
        #expect(clock.adjusted(1) == 1)
        #expect(clock.adjusted(3) == nil)
        #expect(clock.adjusted(6) == 3)
        #expect(clock.elapsed(from: 0, to: 7) == 4)
    }

    @Test("đang tạm dừng thì bỏ mẫu")
    func whilePausedDropsSamples() {
        var clock = RecordingClock()
        clock.pause(at: 2)
        #expect(clock.isPaused)
        #expect(clock.adjusted(4) == nil)
        #expect(clock.elapsed(from: 0, to: 10) == 2)
    }

    @Test("hai khoảng tạm dừng đều được trừ")
    func twoPauseIntervals() {
        var clock = RecordingClock()
        clock.pause(at: 2)
        clock.resume(at: 4)
        clock.pause(at: 6)
        clock.resume(at: 7)
        #expect(clock.adjusted(1) == 1)
        #expect(clock.adjusted(5) == 3)
        #expect(clock.adjusted(6.5) == nil)
        #expect(clock.adjusted(8) == 5)
        #expect(clock.elapsed(from: 0, to: 8) == 5)
        #expect(clock.elapsed(from: 3, to: 6.5) == 2)
    }
}
