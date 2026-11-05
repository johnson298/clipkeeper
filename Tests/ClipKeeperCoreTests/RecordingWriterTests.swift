import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import ClipKeeperCore

/// Đưa mẫu tổng hợp (mốc giờ host giả) qua `RecordingWriter` như SCStream làm, rồi đọc file kết quả.
@Suite("RecordingWriter")
struct RecordingWriterTests {
    static let width = 64
    static let height = 48
    static let fps = 30
    static let sampleRate = 48_000
    static let audioFrames = 1_024
    /// Giờ host lúc bắt đầu — số lớn như giờ host thật để lộ lỗi làm tròn.
    static let hostStart = 500_000.0

    // MARK: - Tiện ích

    private static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("RecordingWriterTests-\(UUID().uuidString).mov")
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
    }

    private static func videoSample(at seconds: Double) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess,
              let pixels else { throw ScreenRecorderError.cannotCreateWriter }
        let format = try CMVideoFormatDescription(imageBuffer: pixels)
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time(seconds), decodeTimeStamp: .invalid)
        return try CMSampleBuffer(imageBuffer: pixels, formatDescription: format, sampleTiming: timing)
    }

    private static func audioSample(at seconds: Double) throws -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
                                   channels: 2, interleaved: false)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audioFrames))!
        pcm.frameLength = AVAudioFrameCount(audioFrames)
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateWithPacketDescriptions(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: format.formatDescription, sampleCount: audioFrames,
            presentationTimeStamp: time(seconds), packetDescriptions: nil, sampleBufferOut: &sample) == noErr,
              let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(
                  sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                  bufferList: pcm.audioBufferList) == noErr else { throw ScreenRecorderError.cannotCreateWriter }
        return sample
    }

    private enum Event {
        case video(Double), audio(Double), pause(Double), resume(Double)

        var time: Double {
            switch self {
            case .video(let t), .audio(let t), .pause(let t), .resume(let t): t
            }
        }

        /// Thứ tự khi cùng mốc: điều khiển trước mẫu.
        var rank: Int {
            switch self {
            case .pause, .resume: 0
            case .video, .audio: 1
            }
        }
    }

    /// Phát mẫu hình (fps, chỉ khi `videoActive`) + tiếng liên tục từ 0 tới `stop`, chèn pause/resume, rồi chốt.
    /// Mẫu được đưa vào theo đúng thứ tự thời gian, chậm vừa đủ để writer (realtime) luôn sẵn sàng.
    private static func record(until stop: Double, pauses: [(Double, Double)],
                               videoActive: (Double) -> Bool = { _ in true }) async throws -> URL {
        let url = temporaryURL()
        let writer = try RecordingWriter(url: url, width: width, height: height, fps: fps,
                                         audioSources: [.system], onFailure: { _ in })
        var events: [Event] = []
        for index in 0..<Int(stop * Double(fps)) {
            let t = Double(index) / Double(fps)
            if videoActive(t) { events.append(.video(t)) }
        }
        for index in 0..<Int(stop * Double(sampleRate) / Double(audioFrames)) {
            events.append(.audio(Double(index * audioFrames) / Double(sampleRate)))
        }
        for (pause, resume) in pauses {
            events.append(.pause(pause))
            events.append(.resume(resume))
        }
        events.sort { ($0.time, $0.rank) < ($1.time, $1.rank) }

        for event in events {
            let host = hostStart + event.time
            switch event {
            case .pause: writer.pause(at: host)
            case .resume: writer.resume(at: host)
            case .video:
                let sample = try videoSample(at: host)
                writer.queue.sync { writer.appendVideo(sample) }
                try await Task.sleep(nanoseconds: 1_000_000)
            case .audio:
                let sample = try audioSample(at: host)
                writer.queue.sync { writer.appendAudio(sample, from: .system) }
            }
        }
        return try await writer.finish(at: hostStart + stop)
    }

    private static func ranges(of url: URL) async throws -> (video: CMTimeRange, audio: CMTimeRange, duration: Double) {
        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        return (try await video.load(.timeRange), try await audio.load(.timeRange),
                try await asset.load(.duration).seconds)
    }

    /// Mốc thời gian (giây) của từng khung hình trong file.
    private static func videoFrameTimes(of url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            if sample.numSamples > 0 { times.append(sample.presentationTimeStamp.seconds) }
        }
        return times.sorted()
    }

    // MARK: - Test

    @Test("không tạm dừng: file dài đúng thời gian quay")
    func recordsWithoutPause() async throws {
        let url = try await Self.record(until: 4, pauses: [])
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try await Self.ranges(of: url)
        #expect(abs(result.duration - 4) < 0.1)
        #expect(result.video.end.seconds > 3.9)
        #expect(result.audio.end.seconds > 3.9)
    }

    @Test("tạm dừng rồi tiếp tục: phần sau khi tiếp tục vẫn được ghi, khoảng dừng bị bỏ")
    func keepsRecordingAfterResume() async throws {
        let url = try await Self.record(until: 6, pauses: [(2, 3.5)])
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try await Self.ranges(of: url)
        #expect(abs(result.duration - 4.5) < 0.1)
        #expect(result.video.end.seconds > 4.4)
        #expect(result.audio.end.seconds > 4.4)
    }

    @Test("màn hình đứng yên khi tiếp tục: khung giữ trong lúc dừng mở lại hình, tiếng vẫn tiếp tục")
    func resumesWithStaticScreen() async throws {
        // Hình chỉ đổi lúc đầu và trong lúc dừng — sau khi tiếp tục không có khung mới nào.
        let url = try await Self.record(until: 6, pauses: [(2, 3.5)]) { $0 < 1 || (2.5..<2.6).contains($0) }
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try await Self.ranges(of: url)
        #expect(abs(result.duration - 4.5) < 0.1)
        #expect(result.audio.end.seconds > 4.4)
        // Khung giữ trong lúc dừng phải được ghi đúng mốc tiếp tục (2 s trên file). Không đếm tổng số khung: input
        // realtime bỏ bớt khung khi test đổ mẫu nhanh hơn thời gian thực, số khung trước khi dừng không cố định.
        let times = try await Self.videoFrameTimes(of: url)
        #expect(times.contains { abs($0 - 2) < 0.05 }, "không có khung ở mốc tiếp tục: \(times)")
        #expect(!times.contains { $0 > 1.05 && $0 < 1.95 }, "có khung trong khoảng hình đứng yên trước khi dừng")
    }

    @Test("dừng khi đang tạm dừng: file kết thúc ở mốc tạm dừng")
    func stopWhilePaused() async throws {
        let url = try await Self.record(until: 5, pauses: [(3, 10)])
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try await Self.ranges(of: url)
        #expect(abs(result.duration - 3) < 0.1)
    }

    @Test("không có khung hình nào: ném noFrames và không để lại file")
    func noFramesThrows() async throws {
        let url = Self.temporaryURL()
        let writer = try RecordingWriter(url: url, width: Self.width, height: Self.height, fps: Self.fps,
                                         audioSources: [], onFailure: { _ in })
        await #expect(throws: ScreenRecorderError.self) { try await writer.finish(at: Self.hostStart + 1) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
