import Foundation
import GRDB

/// Một mục trong lịch sử clipboard. Mục ghim (`isPinned`) chính là snippet.
public struct ClipItem: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: Int64?
    public var kind: ClipKind
    public var plainText: String
    public var richData: Data?
    public var richType: String?
    public var imagePath: String?
    public var imageWidth: Int?
    public var imageHeight: Int?
    public var filePaths: [String]
    public var sourceBundleID: String?
    public var sourceAppName: String?
    public var contentHash: String
    public var createdAt: Date
    public var lastUsedAt: Date
    public var useCount: Int
    public var isPinned: Bool
    public var title: String?
    public var folder: String?
    public var searchText: String

    /// Giới hạn độ dài văn bản đưa vào chỉ mục tìm kiếm.
    static let maxSearchTextLength = 100_000

    static func makeSearchText(plainText: String, title: String?, folder: String?) -> String {
        let head = String(plainText.prefix(maxSearchTextLength))
        let parts = [title, folder, head].compactMap { $0 }.filter { !$0.isEmpty }
        return VietnameseFolding.fold(parts.joined(separator: " "))
    }

    /// Tiêu đề hiển thị: tên ghim, hoặc dòng đầu của nội dung.
    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        switch kind {
        case .image:
            if let w = imageWidth, let h = imageHeight { return "Ảnh \(w)×\(h)" }
            return "Ảnh"
        default:
            let firstLine = plainText
                .split(whereSeparator: \.isNewline)
                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return firstLine.map { String($0.trimmingCharacters(in: .whitespaces).prefix(200)) } ?? ""
        }
    }
}

extension ClipItem: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "clipItem"

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
