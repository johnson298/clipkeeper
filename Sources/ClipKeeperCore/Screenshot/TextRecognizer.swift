import CoreGraphics
import Foundation
import Vision

/// OCR bằng Vision (chạy hoàn toàn trên máy).
public enum TextRecognizer {
    /// Ngôn ngữ ưu tiên; chỉ dùng những ngôn ngữ Vision hỗ trợ.
    private static let preferredLanguages = ["vi-VT", "en-US"]

    /// Nhận dạng chữ (`.accurate`); các dòng sắp từ trên xuống dưới, nối bằng "\n".
    public static func recognize(_ image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try recognizeSync(image))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func recognizeSync(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
        let languages = preferredLanguages.filter(supported.contains)
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        // Vision dùng gốc dưới-trái: maxY lớn hơn = nằm cao hơn.
        let lines = (request.results ?? [])
            .sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
            .compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }
}
