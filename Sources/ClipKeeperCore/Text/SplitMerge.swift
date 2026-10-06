import Foundation

/// Split Copy: tách một đoạn nhiều dòng thành các mục riêng (bỏ dòng trống, cắt khoảng trắng).
public enum TextSplitter {
    public static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Merge & Copy: ký tự nối khi gộp nhiều mục.
public enum MergeSeparator: String, CaseIterable, Identifiable, Sendable {
    case newline
    case comma
    case space
    case tab

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newline: "Xuống dòng"
        case .comma: "Dấu phẩy ( , )"
        case .space: "Khoảng trắng"
        case .tab: "Tab (dán vào bảng tính theo cột)"
        }
    }

    public var separator: String {
        switch self {
        case .newline: "\n"
        case .comma: ", "
        case .space: " "
        case .tab: "\t"
        }
    }

    public func join(_ parts: [String]) -> String {
        parts.joined(separator: separator)
    }
}
