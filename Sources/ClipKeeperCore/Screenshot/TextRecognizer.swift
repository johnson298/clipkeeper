import CoreGraphics
import Foundation
import Vision

/// OCR bằng Vision (chạy hoàn toàn trên máy).
public enum TextRecognizer {
    /// Ngôn ngữ ưu tiên; chỉ dùng những ngôn ngữ Vision hỗ trợ.
    private static let preferredLanguages = ["vi-VT", "en-US"]

    /// Nhận dạng chữ (`.accurate`); xếp dòng bằng `arrange` (chữ cạnh nhau cùng hàng giữ đúng hàng).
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
        let fragments = (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { Fragment(box: observation.boundingBox, text: $0.string) }
        }
        return arrange(fragments)
    }

    /// Một mẩu chữ Vision trả về: hộp chuẩn hoá (0…1, gốc dưới-trái) + nội dung.
    struct Fragment {
        let box: CGRect
        let text: String
    }

    /// Hai mẩu cùng dòng khi chồng dọc ≥ tỉ lệ này của chiều cao mẩu thấp hơn.
    private static let sameRowOverlap: CGFloat = 0.5
    /// Khoảng trống ngang > tỉ lệ này × chiều cao dòng thì nối bằng tab (cột bảng / bố cục hai cột), không thì dấu cách.
    private static let columnGapRatio: CGFloat = 2

    /// Xếp mẩu chữ thành văn bản: gom dòng theo độ chồng dọc, mỗi dòng trái → phải, các dòng trên → dưới nối "\n".
    static func arrange(_ fragments: [Fragment]) -> String {
        // Vision dùng gốc dưới-trái: maxY lớn hơn = nằm cao hơn.
        var rows: [[Fragment]] = []
        for fragment in fragments.sorted(by: { $0.box.maxY > $1.box.maxY }) {
            if let index = rows.firstIndex(where: { isSameRow($0[0].box, fragment.box) }) {
                rows[index].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map(joinRow).joined(separator: "\n")
    }

    /// So với mẩu đầu tiên (cao nhất) của dòng để dòng không "trôi" dần xuống dưới.
    private static func isSameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap > 0 && overlap >= sameRowOverlap * min(a.height, b.height)
    }

    private static func joinRow(_ row: [Fragment]) -> String {
        let sorted = row.sorted { $0.box.minX < $1.box.minX }
        var text = ""
        for (index, fragment) in sorted.enumerated() {
            if index > 0 {
                let previous = sorted[index - 1].box
                let gap = fragment.box.minX - previous.maxX
                let lineHeight = min(previous.height, fragment.box.height)
                text += gap > columnGapRatio * lineHeight ? "\t" : " "
            }
            text += fragment.text
        }
        return text
    }
}
