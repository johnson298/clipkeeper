import Foundation

public struct TransformResult: Equatable, Sendable {
    public let text: String
    public let warning: String?

    public init(text: String, warning: String? = nil) {
        self.text = text
        self.warning = warning
    }
}

/// Các phép biến đổi văn bản trước khi paste. Mỗi case là hàm thuần String → String.
public enum TextTransform: String, CaseIterable, Identifiable, Sendable {
    case plainText
    case trim
    case removeBlankLines
    case joinLines
    case upper
    case lower
    case titleCase
    case sentenceCase
    case removeDiacritics
    case urlEncode
    case urlDecode
    case prettyJSON

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .plainText: "Plain text (bỏ định dạng)"
        case .trim: "Xoá khoảng trắng đầu/cuối"
        case .removeBlankLines: "Xoá dòng trống"
        case .joinLines: "Gộp thành 1 dòng"
        case .upper: "VIẾT HOA"
        case .lower: "viết thường"
        case .titleCase: "Viết Hoa Mỗi Từ"
        case .sentenceCase: "Viết hoa đầu câu"
        case .removeDiacritics: "Bỏ dấu tiếng Việt"
        case .urlEncode: "URL encode"
        case .urlDecode: "URL decode"
        case .prettyJSON: "Format JSON"
        }
    }

    private static let vietnamese = Locale(identifier: "vi_VN")

    public func apply(_ s: String) -> TransformResult {
        switch self {
        case .plainText:
            return TransformResult(text: s)
        case .trim:
            return TransformResult(text: s.trimmingCharacters(in: .whitespacesAndNewlines))
        case .removeBlankLines:
            let lines = Self.lines(of: s).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return TransformResult(text: lines.joined(separator: "\n"))
        case .joinLines:
            let parts = Self.lines(of: s)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return TransformResult(text: parts.joined(separator: " "))
        case .upper:
            return TransformResult(text: s.uppercased(with: Self.vietnamese))
        case .lower:
            return TransformResult(text: s.lowercased(with: Self.vietnamese))
        case .titleCase:
            return TransformResult(text: s.capitalized(with: Self.vietnamese))
        case .sentenceCase:
            return TransformResult(text: Self.sentenceCased(s))
        case .removeDiacritics:
            return TransformResult(text: VietnameseFolding.removeDiacritics(s))
        case .urlEncode:
            let encoded = s.addingPercentEncoding(withAllowedCharacters: Self.urlUnreserved) ?? s
            return TransformResult(text: encoded)
        case .urlDecode:
            guard let decoded = s.removingPercentEncoding else {
                return TransformResult(text: s, warning: "Chuỗi URL-encoded không hợp lệ")
            }
            return TransformResult(text: decoded)
        case .prettyJSON:
            return Self.prettyJSON(s)
        }
    }

    // MARK: - Helpers

    private static let urlUnreserved: CharacterSet = {
        var set = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        set.insert(charactersIn: "-._~")
        return set
    }()

    private static func lines(of s: String) -> [String] {
        s.components(separatedBy: .newlines)
    }

    private static func sentenceCased(_ s: String) -> String {
        let lowered = s.lowercased(with: vietnamese)
        var result = ""
        result.reserveCapacity(lowered.count)
        var capitalizeNext = true
        for ch in lowered {
            if capitalizeNext, ch.isLetter {
                result += String(ch).uppercased(with: vietnamese)
                capitalizeNext = false
            } else {
                result.append(ch)
            }
            if ".!?\n".contains(ch) {
                capitalizeNext = true
            }
        }
        return result
    }

    private static func prettyJSON(_ s: String) -> TransformResult {
        let invalid = TransformResult(text: s, warning: "JSON không hợp lệ")
        guard let data = s.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let pretty = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
              ),
              let text = String(data: pretty, encoding: .utf8)
        else {
            return invalid
        }
        return TransformResult(text: text)
    }
}
