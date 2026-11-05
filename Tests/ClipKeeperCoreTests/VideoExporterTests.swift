import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ClipKeeperCore

@Suite("VideoExporter")
struct VideoExporterTests {
    static let size = CGSize(width: 64, height: 48)
    static let duration = 2.0

    // MARK: - Tiện ích

    /// Thư mục tạm riêng cho một test; gọi `cleanup` để dọn.
    private struct Workspace {
        let directory: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("VideoExporterTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
        func cleanup() { try? FileManager.default.removeItem(at: directory) }
    }

    /// Thu thập giá trị tiến độ từ luồng bất kỳ.
    private final class ProgressLog: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [Double] = []

        func append(_ value: Double) { lock.withLock { storage.append(value) } }
        var values: [Double] { lock.withLock { storage } }
    }

    private static func freshEdit() -> RecordingEdit {
        RecordingEdit(sourceDuration: duration, videoSize: size)
    }

    private static func seconds(of url: URL) async throws -> Double {
        try await AVURLAsset(url: url).load(.duration).seconds
    }

    private static func tracks(of url: URL, _ type: AVMediaType) async throws -> [AVAssetTrack] {
        try await AVURLAsset(url: url).loadTracks(withMediaType: type)
    }

    @discardableResult
    private static func export(_ source: URL, edit: RecordingEdit, format: VideoFormat, to url: URL,
                               ifExists policy: VideoExporter.ExistingFilePolicy = .keepBoth,
                               progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try await VideoExporter.export(asset: AVURLAsset(url: source), edit: edit, format: format,
                                       to: url, ifExists: policy, progress: progress)
    }

    /// Màu RGBA của pixel (x, y) tính từ góc trên-trái.
    private static func pixel(of image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let offset = (y * width + x) * 4
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2])
    }

    /// Bốn byte "ftyp" + brand chính của file ISO/QuickTime.
    private static func fileTypeBrand(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return String(decoding: data[4..<12], as: UTF8.self)
    }

    // MARK: - Video tổng hợp

    /// Video 10 fps (mặc định 64×48, H.264): giây đầu góc trên-trái đỏ, phần còn lại xanh lá; sau đó toàn xanh dương.
    /// Mỗi track âm thanh là sine 440 Hz, 48 kHz, mono (mã hoá AAC). `audioStarts[i]`: giây track `i` bắt đầu có
    /// mẫu (bội số 0,1 s; trước đó track trống); track trong `silentTracks` chỉ chứa mẫu 0.
    static func makeSampleVideo(in directory: URL, duration: Double = duration, audioTracks: Int,
                                size: CGSize = size, codec: AVVideoCodecType = .h264,
                                audioStarts: [Double] = [], silentTracks: Set<Int> = []) async throws -> URL {
        let url = directory.appendingPathComponent("source.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let width = Int(size.width)
        let height = Int(size.height)

        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)

        let audios = (0..<audioTracks).map { _ in
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
            ])
        }
        for input in audios {
            input.expectsMediaDataInRealTime = false
            writer.add(input)
        }

        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let fps = 10
        let sampleRate = 48_000
        let samplesPerFrame = sampleRate / fps
        let frameCount = Int(duration * Double(fps))
        var feeders = [Feeder(input: video, count: frameCount) { index in
            let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
            let isFirstSecond = Double(index) / Double(fps) < 1
            guard let buffer = try? makeFrame(width: width, height: height, isFirstSecond: isFirstSecond) else {
                return false
            }
            return adaptor.append(buffer, withPresentationTime: time)
        }]
        for (track, input) in audios.enumerated() {
            let firstFrame = Int(((audioStarts.indices.contains(track) ? audioStarts[track] : 0) * Double(fps))
                .rounded())
            let amplitude = silentTracks.contains(track) ? 0 : 0.5
            feeders.append(Feeder(input: input, count: frameCount - firstFrame) { index in
                guard let sample = try? makeSineBuffer(startSample: (firstFrame + index) * samplesPerFrame,
                                                       count: samplesPerFrame, sampleRate: sampleRate,
                                                       amplitude: amplitude) else { return false }
                return input.append(sample)
            })
        }
        // Mỗi input tự nạp khi sẵn sàng để writer tự xen kẽ các track (nạp tuần tự dễ bị kẹt).
        let results = await withTaskGroup(of: Bool.self) { group in
            for feeder in feeders { group.addTask { await feeder.run() } }
            return await group.reduce(into: [Bool]()) { $0.append($1) }
        }
        guard results.allSatisfy({ $0 }) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }

    /// Nạp `count` mẫu vào một input qua `requestMediaDataWhenReady`.
    private final class Feeder: @unchecked Sendable {
        private let input: AVAssetWriterInput
        private let count: Int
        private let append: (Int) -> Bool
        private let queue = DispatchQueue(label: "VideoExporterTests.Feeder")
        private var index = 0
        private var isDone = false

        init(input: AVAssetWriterInput, count: Int, append: @escaping (Int) -> Bool) {
            self.input = input
            self.count = count
            self.append = append
        }

        func run() async -> Bool {
            await withCheckedContinuation { continuation in
                input.requestMediaDataWhenReady(on: queue) { [self] in
                    while !isDone, input.isReadyForMoreMediaData {
                        let isSuccess = index < count && append(index)
                        index += 1
                        guard isSuccess, index < count else {
                            isDone = true
                            input.markAsFinished()
                            continuation.resume(returning: isSuccess)
                            return
                        }
                    }
                }
            }
        }
    }

    private static func makeFrame(width: Int, height: Int, isFirstSecond: Bool) throws -> CVPixelBuffer {
        var output: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &output)
        guard status == kCVReturnSuccess, let buffer = output else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                // BGRA
                let color: (UInt8, UInt8, UInt8)
                if !isFirstSecond {
                    color = (255, 0, 0)
                } else if x < width / 2, y < height / 2 {
                    color = (0, 0, 255)
                } else {
                    color = (0, 255, 0)
                }
                let offset = y * rowBytes + x * 4
                base[offset] = color.0
                base[offset + 1] = color.1
                base[offset + 2] = color.2
                base[offset + 3] = 255
            }
        }
        return buffer
    }

    private static func makeSineBuffer(startSample: Int, count: Int, sampleRate: Int,
                                       amplitude: Double) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &format) == noErr,
              let format else { throw CocoaError(.fileWriteUnknown) }

        let samples: [Int16] = (0..<count).map { offset in
            let phase = 2 * Double.pi * 440 * Double(startSample + offset) / Double(sampleRate)
            return Int16(sin(phase) * amplitude * Double(Int16.max))
        }
        let length = count * 2
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr,
              let block else { throw CocoaError(.fileWriteUnknown) }
        let copied = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                          dataLength: length)
        }
        guard copied == noErr else { throw CocoaError(.fileWriteUnknown) }

        var sample: CMSampleBuffer?
        let time = CMTime(value: CMTimeValue(startSample), timescale: CMTimeScale(sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample) == noErr,
              let sample else { throw CocoaError(.fileWriteUnknown) }
        return sample
    }

    // MARK: - Tests

    @Test("không sửa gì thì giữ thời lượng, kích thước và báo tiến độ tới 1")
    func exportWithoutEditsKeepsDurationAndSize() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        let output = space.file("out.mp4")
        let log = ProgressLog()

        try await Self.export(source, edit: Self.freshEdit(), format: .mp4, to: output) { log.append($0) }

        let seconds = try await Self.seconds(of: output)
        #expect(abs(seconds - 2.0) <= 0.15)
        let video = try #require(try await Self.tracks(of: output, .video).first)
        let natural = try await video.load(.naturalSize)
        #expect(natural == Self.size)
        #expect(log.values.last == 1)
        #expect(log.values.allSatisfy { (0...1).contains($0) })
    }

    @Test("xoá đoạn giữa làm video ngắn lại")
    func removedMiddleShortensVideo() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        var edit = Self.freshEdit()
        edit.split(at: 0.5)
        edit.split(at: 1.5)
        edit.setRemoved(true, segmentAt: 1)
        let output = space.file("out.mp4")

        try await Self.export(source, edit: edit, format: .mp4, to: output)

        let seconds = try await Self.seconds(of: output)
        #expect(abs(seconds - 1.0) <= 0.15)
    }

    @Test("tốc độ 2× làm thời lượng giảm một nửa")
    func doubleSpeedHalvesDuration() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 2)
        var edit = Self.freshEdit()
        edit.setSpeed(.double, segmentAt: 0)
        let output = space.file("out.mp4")

        try await Self.export(source, edit: edit, format: .mp4, to: output)

        let seconds = try await Self.seconds(of: output)
        #expect(abs(seconds - 1.0) <= 0.15)
        // Âm thanh (kể cả khi phải trộn hai track) cũng được tăng tốc.
        let audio = try await Self.tracks(of: output, .audio)
        #expect(audio.count == 1)
        let audioRange = try #require(try await audio.first?.load(.timeRange))
        #expect(abs(audioRange.duration.seconds - 1.0) <= 0.15)
    }

    @Test("crop đổi kích thước khung và giữ đúng vùng trên-trái")
    func cropChangesRenderSize() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 2)
        var edit = Self.freshEdit()
        edit.setCrop(CGRect(x: 0, y: 0, width: 32, height: 24))
        let output = space.file("out.mp4")

        try await Self.export(source, edit: edit, format: .mp4, to: output)

        let video = try #require(try await Self.tracks(of: output, .video).first)
        let natural = try await video.load(.naturalSize)
        #expect(natural == CGSize(width: 32, height: 24))

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: CMTime(seconds: 0.2, preferredTimescale: 600))
        let center = Self.pixel(of: image, x: image.width / 2, y: image.height / 2)
        #expect(center.r > 200)
        #expect(center.g < 60)
    }

    @Test("nguồn có hai track âm thanh thì bản xuất có đúng một track đã trộn")
    func twoAudioTracksMixIntoOne() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 2)
        let sourceAudio = try await Self.tracks(of: source, .audio)
        try #require(sourceAudio.count == 2)
        let output = space.file("out.mp4")

        try await Self.export(source, edit: Self.freshEdit(), format: .mp4, to: output)

        let audio = try await Self.tracks(of: output, .audio)
        #expect(audio.count == 1)
        let video = try await Self.tracks(of: output, .video)
        #expect(video.count == 1)
        let audioRange = try #require(try await audio.first?.load(.timeRange))
        #expect(abs(audioRange.duration.seconds - 2.0) <= 0.15)
        let seconds = try await Self.seconds(of: output)
        #expect(abs(seconds - 2.0) <= 0.15)
    }

    @Test("nguồn không có âm thanh thì bản xuất không có track âm thanh")
    func silentSourceHasNoAudioTrack() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 0)
        let output = space.file("out.mp4")

        try await Self.export(source, edit: Self.freshEdit(), format: .mp4, to: output)

        let audio = try await Self.tracks(of: output, .audio)
        #expect(audio.isEmpty)
    }

    @Test("định dạng mov dùng container QuickTime")
    func movUsesQuickTimeContainer() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        let output = space.file("out.mov")

        try await Self.export(source, edit: Self.freshEdit(), format: .mov, to: output)

        let video = try await Self.tracks(of: output, .video)
        #expect(video.count == 1)
        #expect(try Self.fileTypeBrand(of: output) == "ftypqt  ")
    }

    @Test("GIF có 12 khung mỗi giây và giữ kích thước")
    func gifHasTwelveFramesPerSecond() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        let output = space.file("out.gif")
        let log = ProgressLog()

        try await Self.export(source, edit: Self.freshEdit(), format: .gif, to: output) { log.append($0) }

        let imageSource = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetCount(imageSource) == 24)
        let first = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        #expect(first.width == 64)
        #expect(first.height == 48)
        #expect(log.values.last == 1)
    }

    @Test("xoá hết thì báo không có gì để xuất")
    func emptyEditThrows() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 0)
        var edit = Self.freshEdit()
        edit.setRemoved(true, segmentAt: 0)
        let output = space.file("out.mp4")

        await #expect(throws: VideoExportError.nothingToExport) {
            try await Self.export(source, edit: edit, format: .mp4, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("huỷ Task thì ném cancelled và không để lại file dở", arguments: [VideoFormat.mp4, .gif])
    func cancellationThrowsAndRemovesFile(format: VideoFormat) async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        let output = space.file("out.\(format.fileExtension)")
        let edit = Self.freshEdit()

        let task = Task {
            try await Self.export(source, edit: edit, format: format, to: output)
        }
        task.cancel()
        let result = await task.result

        #expect(throws: VideoExportError.cancelled) { try result.get() }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    /// Huỷ một Task ngay khi có giá trị tiến độ đầu tiên (kể cả khi tiến độ tới trước lúc gán Task).
    private final class CancelOnProgress: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Error>?
        private var isRequested = false

        func attach(_ task: Task<Void, Error>) {
            let shouldCancel = lock.withLock { self.task = task; return isRequested }
            if shouldCancel { task.cancel() }
        }

        func progressed() {
            let task = lock.withLock { isRequested = true; return self.task }
            task?.cancel()
        }
    }

    @Test("huỷ giữa chừng thì ném cancelled và không để lại file dở",
          arguments: [(VideoFormat.mp4, 2), (.mov, 1), (.gif, 0)])
    func cancellationMidwayThrowsAndRemovesFile(format: VideoFormat, audioTracks: Int) async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: audioTracks)
        let output = space.file("out.\(format.fileExtension)")
        let edit = Self.freshEdit()
        let canceller = CancelOnProgress()

        let task = Task {
            _ = try await Self.export(source, edit: edit, format: format, to: output) { _ in canceller.progressed() }
        }
        canceller.attach(task)
        let result = await task.result

        #expect(throws: VideoExportError.cancelled) { try result.get() }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        let strays = try Self.strayFiles(in: space, keeping: [source])
        #expect(strays.isEmpty, "file sót lại: \(strays)")
    }

    /// File trong thư mục test ngoài các file được giữ (bắt file tạm bị bỏ sót).
    private static func strayFiles(in space: Workspace, keeping kept: [URL]) throws -> [String] {
        let names = Set(kept.map(\.lastPathComponent))
        return try FileManager.default.contentsOfDirectory(atPath: space.directory.path)
            .filter { !names.contains($0) }
    }

    @Test("huỷ giữa chừng không làm mất file đích đang có", arguments: [VideoFormat.mp4, .gif])
    func cancellationKeepsExistingTarget(format: VideoFormat) async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 2)
        let output = space.file("out.\(format.fileExtension)")
        let original = Data("bản cũ".utf8)
        try original.write(to: output)
        let edit = Self.freshEdit()
        let canceller = CancelOnProgress()

        let task = Task {
            _ = try await Self.export(source, edit: edit, format: format, to: output) { _ in canceller.progressed() }
        }
        canceller.attach(task)
        let result = await task.result

        #expect(throws: VideoExportError.cancelled) { try result.get() }
        #expect(try Data(contentsOf: output) == original)
        let strays = try Self.strayFiles(in: space, keeping: [source, output])
        #expect(strays.isEmpty, "file sót lại: \(strays)")
    }

    @Test("xuất lỗi không làm mất file đích đang có")
    func failureKeepsExistingTarget() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 0)
        let output = space.file("out.gif")
        let original = Data("bản cũ".utf8)
        try original.write(to: output)
        // Bản sửa dài hơn giới hạn GIF → lỗi trước khi giải mã khung nào.
        let edit = RecordingEdit(sourceDuration: GifPlan.maxDuration + 1, videoSize: Self.size)

        await #expect(throws: VideoExportError.gifTooLong) {
            try await Self.export(source, edit: edit, format: .gif, to: output)
        }
        #expect(try Data(contentsOf: output) == original)
    }

    @Test("GIF dài quá giới hạn thì báo lỗi trước khi giải mã")
    func gifLongerThanLimitThrows() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 0)
        let output = space.file("out.gif")
        let edit = RecordingEdit(sourceDuration: GifPlan.maxDuration + 0.5, videoSize: Self.size)

        await #expect(throws: VideoExportError.gifTooLong) {
            try await Self.export(source, edit: edit, format: .gif, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(VideoExportError.gifTooLong.errorDescription
            == "GIF chỉ hỗ trợ video tối đa 60 giây — hãy cắt ngắn hoặc lưu MP4.")
    }

    @Test("xuất thành công thì thay file đích đang có")
    func successReplacesExistingTarget() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        let output = space.file("out.mp4")
        try Data("bản cũ".utf8).write(to: output)

        let saved = try await Self.export(source, edit: Self.freshEdit(), format: .mp4, to: output, ifExists: .replace)

        #expect(saved == output)
        let video = try await Self.tracks(of: output, .video)
        #expect(video.count == 1)
        let strays = try Self.strayFiles(in: space, keeping: [source, output])
        #expect(strays.isEmpty, "file sót lại: \(strays)")
    }

    @Test("không cho ghi đè lên chính bản quay gốc")
    func exportingOverSourceThrows() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 1)
        let before = try Data(contentsOf: source)

        await #expect(throws: VideoExportError.overwritesSource) {
            try await Self.export(source, edit: Self.freshEdit(), format: .mov, to: source)
        }
        #expect(try Data(contentsOf: source) == before)
    }

    @Test("preview áp dụng cắt, tốc độ và crop")
    func previewAppliesEdits() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 2)
        var edit = Self.freshEdit()
        edit.split(at: 1)
        edit.setSpeed(.double, segmentAt: 1)
        edit.setCrop(CGRect(x: 0, y: 0, width: 32, height: 24))

        let preview = try await VideoExporter.makePreview(asset: AVURLAsset(url: source), edit: edit)

        #expect(abs(preview.composition.duration.seconds - 1.5) <= 0.05)
        #expect(preview.composition.tracks(withMediaType: .audio).count == 2)
        #expect(preview.videoComposition?.renderSize == CGSize(width: 32, height: 24))
    }

    // MARK: - Trùng tên

    @Test("đích đã có file thì giữ nguyên file đó và lưu sang tên \" (2)\"")
    func existingTargetIsKeptAndNextNameUsed() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, duration: 0.5, audioTracks: 0)
        let output = space.file("ClipKeeper 2026-11-05 at 10.00.00.mp4")
        let original = Data("bản của cửa sổ khác".utf8)
        try original.write(to: output)
        let edit = RecordingEdit(sourceDuration: 0.5, videoSize: Self.size)

        let saved = try await Self.export(source, edit: edit, format: .mp4, to: output)

        #expect(saved.lastPathComponent == "ClipKeeper 2026-11-05 at 10.00.00 (2).mp4")
        #expect(try Data(contentsOf: output) == original)
        #expect(try await Self.tracks(of: saved, .video).count == 1)
        let strays = try Self.strayFiles(in: space, keeping: [source, output, saved])
        #expect(strays.isEmpty, "file sót lại: \(strays)")
    }

    @Test("tên đã có số thì tăng số tiếp theo")
    func numberedTargetIncrementsCounter() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, duration: 0.5, audioTracks: 0)
        let output = space.file("clip (2).mov")
        try Data().write(to: output)
        try Data().write(to: space.file("clip (3).mov"))
        let edit = RecordingEdit(sourceDuration: 0.5, videoSize: Self.size)

        let saved = try await Self.export(source, edit: edit, format: .mov, to: output)

        #expect(saved.lastPathComponent == "clip (4).mov")
    }

    @Test("hai lần xuất cùng lúc vào cùng một tên thì không lần nào đè lần kia")
    func concurrentExportsToSameNameKeepBoth() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, duration: 0.5, audioTracks: 0)
        let output = space.file("same second.mp4")
        let edit = RecordingEdit(sourceDuration: 0.5, videoSize: Self.size)

        async let first = Self.export(source, edit: edit, format: .mp4, to: output)
        async let second = Self.export(source, edit: edit, format: .mp4, to: output)
        let saved = try await [first, second]

        #expect(Set(saved).count == 2)
        #expect(Set(saved.map(\.lastPathComponent)) == ["same second.mp4", "same second (2).mp4"])
        for url in saved {
            #expect(try await Self.tracks(of: url, .video).count == 1)
        }
    }

    // MARK: - HEVC khi quá giới hạn H.264

    @Test("khung rộng hơn giới hạn H.264 thì xuất HEVC, giữ nguyên kích thước", arguments: [VideoFormat.mp4, .mov])
    func oversizedFrameExportsHEVC(format: VideoFormat) async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let size = CGSize(width: 4352, height: 128)
        try #require(!H264Limits.fits(size))
        let source = try await Self.makeSampleVideo(in: space.directory, duration: 0.3, audioTracks: 1,
                                                    size: size, codec: .hevc)
        let output = space.file("wide.\(format.fileExtension)")
        let edit = RecordingEdit(sourceDuration: 0.3, videoSize: size)

        let saved = try await Self.export(source, edit: edit, format: format, to: output)

        let video = try #require(try await Self.tracks(of: saved, .video).first)
        let (natural, formats) = try await video.load(.naturalSize, .formatDescriptions)
        #expect(natural == size)
        let codec = try #require(formats.first.map(CMFormatDescriptionGetMediaSubType))
        #expect(codec == kCMVideoCodecType_HEVC)
    }

    @Test("khung trong giới hạn H.264 thì vẫn xuất H.264")
    func regularFrameExportsH264() async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        let source = try await Self.makeSampleVideo(in: space.directory, duration: 0.5, audioTracks: 0)
        let edit = RecordingEdit(sourceDuration: 0.5, videoSize: Self.size)

        let saved = try await Self.export(source, edit: edit, format: .mp4, to: space.file("out.mp4"))

        let video = try #require(try await Self.tracks(of: saved, .video).first)
        let formats = try await video.load(.formatDescriptions)
        #expect(formats.first.map(CMFormatDescriptionGetMediaSubType) == kCMVideoCodecType_H264)
    }

    // MARK: - Đồng bộ tiếng sau khi trộn

    /// Giây đầu tiên track âm thanh (đầu tiên) của `url` có biên độ vượt `threshold` (tỉ lệ so với Int16.max).
    private static func firstLoudTime(of url: URL, threshold: Double = 0.1) async throws -> Double? {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        try #require(reader.startReading())
        let limit = Int16(threshold * Double(Int16.max))
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let count = CMSampleBufferGetNumSamples(buffer)
            var samples = [Int16](repeating: 0, count: count)
            let status = samples.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 2, destination: raw.baseAddress!)
            }
            try #require(status == noErr)
            if let index = samples.firstIndex(where: { abs(Int32($0)) > Int32(limit) }) {
                reader.cancelReading()
                return CMSampleBufferGetPresentationTimeStamp(buffer).seconds + Double(index) / 48_000
            }
        }
        return nil
    }

    @Test("track âm thanh bắt đầu trễ 0,3 s vẫn ở đúng 0,3 s sau khi trộn",
          arguments: [[0.0, 0.3], [0.3, 0.3]])
    func lateAudioTrackKeepsSyncAfterMixdown(audioStarts: [Double]) async throws {
        let space = try Workspace()
        defer { space.cleanup() }
        // Track 0 chỉ có mẫu 0 (im lặng), track 1 là sine bắt đầu ở 0,3 s.
        let source = try await Self.makeSampleVideo(in: space.directory, audioTracks: 2,
                                                    audioStarts: audioStarts, silentTracks: [0])

        let saved = try await Self.export(source, edit: Self.freshEdit(), format: .mp4,
                                          to: space.file("out.mp4"))

        let seconds = try await Self.seconds(of: saved)
        #expect(abs(seconds - 2.0) <= 0.15)
        #expect(try await Self.tracks(of: saved, .audio).count == 1)
        let onset = try #require(try await Self.firstLoudTime(of: saved))
        #expect(abs(onset - 0.3) <= 0.05, "tiếng bắt đầu ở \(onset) s")
    }
}
