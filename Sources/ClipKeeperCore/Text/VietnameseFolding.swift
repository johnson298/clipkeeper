import Foundation

/// Bỏ dấu tiếng Việt để so khớp tìm kiếm ("Địa chỉ" ~ "dia chi").
public enum VietnameseFolding {
    /// Bỏ dấu + đ→d + lowercase.
    public static func fold(_ s: String) -> String {
        removeDiacritics(s).lowercased()
    }

    /// Bỏ dấu + đ→d, giữ nguyên hoa/thường.
    public static func removeDiacritics(_ s: String) -> String {
        s.replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "vi_VN"))
    }
}
