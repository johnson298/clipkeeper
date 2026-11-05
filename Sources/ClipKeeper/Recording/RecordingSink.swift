import ClipKeeperCore
import CoreMedia
import ScreenCaptureKit

/// Cầu nối `SCStream` → `RecordingWriter`: lọc khung chưa hoàn chỉnh, đổi loại output sang nguồn âm.
///
/// `@unchecked Sendable`: chỉ có thuộc tính `let`. Mẫu tới trên `writer.queue` (đăng ký làm sampleHandlerQueue),
/// đúng hàng đợi mà `RecordingWriter` yêu cầu; callback delegate chỉ gọi `onStop` (bất biến).
@available(macOS 15.0, *)
final class RecordingSink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let writer: RecordingWriter
    private let onStop: @Sendable (Error) -> Void

    init(writer: RecordingWriter, onStop: @escaping @Sendable (Error) -> Void) {
        self.writer = writer
        self.onStop = onStop
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            if Self.isComplete(sampleBuffer) { writer.appendVideo(sampleBuffer) }
        case .audio: writer.appendAudio(sampleBuffer, from: .system)
        case .microphone: writer.appendAudio(sampleBuffer, from: .microphone)
        @unknown default: return
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStop(error)
    }

    /// Chỉ khung `.complete` mang ảnh mới; `.idle`/`.blank`/… không có (hoặc không đổi) nội dung.
    private static func isComplete(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }
}
