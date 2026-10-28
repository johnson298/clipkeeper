import Foundation
import GRDB

public enum ClipStoreError: Error, Equatable {
    case notFound
    case notEditable
    case emptyContent
}

public enum ClipFilter: String, CaseIterable, Identifiable, Sendable {
    case all, frontmostApp, text, image, file, link, pinned

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "Tất cả"
        case .frontmostApp: "App này"
        case .text: "Text"
        case .image: "Ảnh"
        case .file: "File"
        case .link: "Link"
        case .pinned: "Ghim"
        }
    }
}

/// Truy cập lịch sử clipboard: thêm (có chống trùng), tìm kiếm, ghim, dọn dẹp.
public final class ClipStore: @unchecked Sendable {
    public static let defaultHistoryLimit = 1_000

    private let db: DatabaseQueue
    private let images: ImageStore
    private let limitLock = NSLock()
    private var _historyLimit = ClipStore.defaultHistoryLimit

    /// Số mục chưa ghim tối đa được giữ.
    public var historyLimit: Int {
        get { limitLock.withLock { _historyLimit } }
        set { limitLock.withLock { _historyLimit = max(1, newValue) } }
    }

    public init(db: DatabaseQueue, images: ImageStore) {
        self.db = db
        self.images = images
    }

    public func imageURL(for item: ClipItem) -> URL? {
        item.imagePath.map(images.url(for:))
    }

    // MARK: - Insert

    /// Thêm mục mới, hoặc đưa mục trùng nội dung lên đầu. Kiểm tra trùng + thêm trong cùng một transaction
    /// nên các lần copy dồn dập không đụng ràng buộc UNIQUE.
    @discardableResult
    public func insert(_ clip: CapturedClip, now: Date = .now) throws -> ClipItem {
        var savedImage: String?
        do {
            let (item, isNew) = try db.write { db -> (ClipItem, Bool) in
                if var existing = try ClipItem.filter(Column("contentHash") == clip.contentHash).fetchOne(db) {
                    existing.lastUsedAt = now
                    try existing.update(db, columns: ["lastUsedAt"])
                    return (existing, false)
                }
                savedImage = try clip.png.map { try images.save($0) }
                var item = Self.makeItem(from: clip, imageName: savedImage, now: now)
                try item.insert(db)
                return (item, true)
            }
            if isNew { try prune() }
            return item
        } catch {
            savedImage.map(images.delete)
            throw error
        }
    }

    private static func makeItem(from clip: CapturedClip, imageName: String?, now: Date) -> ClipItem {
        ClipItem(
            id: nil,
            kind: clip.kind,
            plainText: clip.plainText,
            richData: clip.richData,
            richType: clip.richType,
            imagePath: imageName,
            imageWidth: clip.imageSize.map { Int($0.width) },
            imageHeight: clip.imageSize.map { Int($0.height) },
            filePaths: clip.filePaths,
            sourceBundleID: clip.sourceBundleID,
            sourceAppName: clip.sourceAppName,
            contentHash: clip.contentHash,
            createdAt: now,
            lastUsedAt: now,
            useCount: 0,
            isPinned: false,
            title: nil,
            folder: nil,
            searchText: ClipItem.makeSearchText(plainText: clip.plainText, title: nil, folder: nil)
        )
    }

    // MARK: - Query

    public func item(id: Int64) throws -> ClipItem? {
        try db.read { try ClipItem.fetchOne($0, key: id) }
    }

    /// `frontmostBundleID` chỉ dùng cho tab `.frontmostApp` (nil → không có kết quả).
    public func search(
        _ query: String, filter: ClipFilter, frontmostBundleID: String? = nil, limit: Int = 200
    ) throws -> [ClipItem] {
        let folded = VietnameseFolding.fold(query).trimmingCharacters(in: .whitespacesAndNewlines)
        return try db.read { db in
            let base = Self.filtered(ClipItem.all(), by: filter, frontmostBundleID: frontmostBundleID)
            guard !folded.isEmpty else {
                return try base.limit(limit).fetchAll(db)
            }
            let tokens = Self.tokens(in: folded)
            if !tokens.isEmpty, let pattern = try? FTS5Pattern(rawPattern: Self.prefixPattern(tokens)) {
                let ftsIDs = try Int64.fetchAll(
                    db, sql: "SELECT rowid FROM clipItem_ft WHERE clipItem_ft MATCH ?", arguments: [pattern]
                )
                let hits = try base.filter(ftsIDs.contains(Column("id"))).limit(limit).fetchAll(db)
                if !hits.isEmpty { return hits }
            }
            // Fallback: so khớp chuỗi con (ký tự đặc biệt, hoặc khớp giữa từ).
            let terms = tokens.isEmpty ? [folded] : folded.split(whereSeparator: \.isWhitespace).map(String.init)
            var request = base
            for term in terms {
                request = request.filter(Column("searchText").like("%\(Self.escapeLike(term))%", escape: "\\"))
            }
            return try request.limit(limit).fetchAll(db)
        }
    }

    public func folders() throws -> [String] {
        try db.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT DISTINCT folder FROM clipItem WHERE isPinned = 1 AND folder IS NOT NULL ORDER BY folder"
            )
        }
    }

    public func unpinnedCount() throws -> Int {
        try db.read { try ClipItem.filter(Column("isPinned") == false).fetchCount($0) }
    }

    public func countOlderThan(_ cutoff: Date) throws -> Int {
        try db.read { try Self.olderThan(cutoff).fetchCount($0) }
    }

    // MARK: - Mutations

    /// Sửa nội dung một mục text/link. Nếu nội dung mới trùng một mục khác, gộp hai mục
    /// (giữ ghim/tên/thư mục của mục kia nếu mục này chưa có).
    @discardableResult
    public func updateContent(id: Int64, text: String) throws -> ClipItem {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ClipStoreError.emptyContent }
        let clip = CapturePolicy.textClip(text)
        let (item, removedImage) = try db.write { db -> (ClipItem, String?) in
            guard var item = try ClipItem.fetchOne(db, key: id) else { throw ClipStoreError.notFound }
            guard [.text, .richText, .url].contains(item.kind) else { throw ClipStoreError.notEditable }
            // Không đổi chữ → giữ nguyên (không làm mất định dạng của mục rich text).
            if text == item.plainText { return (item, nil) }
            var removedImage: String?
            if let duplicate = try ClipItem
                .filter(Column("contentHash") == clip.contentHash && Column("id") != id)
                .fetchOne(db)
            {
                item.isPinned = item.isPinned || duplicate.isPinned
                item.title = item.title ?? duplicate.title
                item.folder = item.folder ?? duplicate.folder
                item.useCount += duplicate.useCount
                removedImage = duplicate.imagePath
                try duplicate.delete(db)
            }
            item.kind = clip.kind
            item.plainText = clip.plainText
            item.richData = nil
            item.richType = nil
            item.contentHash = clip.contentHash
            item.searchText = ClipItem.makeSearchText(plainText: item.plainText, title: item.title, folder: item.folder)
            try item.update(db)
            return (item, removedImage)
        }
        removedImage.map(images.delete)
        return item
    }

    /// Tạo mục ghim gõ tay (số tài khoản, template…). Nếu nội dung đã có thì ghim mục đó
    /// và cập nhật tên/thư mục (để trống = giữ cái cũ), không tạo bản trùng.
    @discardableResult
    public func createPinned(text: String, title: String?, folder: String?, now: Date = .now) throws -> ClipItem {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ClipStoreError.emptyContent }
        let clip = CapturePolicy.textClip(text)
        return try db.write { db in
            var item = try ClipItem.filter(Column("contentHash") == clip.contentHash).fetchOne(db)
                ?? Self.makeItem(from: clip, imageName: nil, now: now)
            item.isPinned = true
            item.title = Self.nonBlank(title) ?? item.title
            item.folder = Self.nonBlank(folder) ?? item.folder
            item.lastUsedAt = now
            item.searchText = ClipItem.makeSearchText(plainText: item.plainText, title: item.title, folder: item.folder)
            try item.save(db)
            return item
        }
    }

    /// Xoá các mục chưa ghim dùng lần cuối trước `cutoff`. Trả về số mục đã xoá.
    @discardableResult
    public func pruneOlderThan(_ cutoff: Date) throws -> Int {
        let removed = try db.write { db -> [ClipItem] in
            let stale = try Self.olderThan(cutoff).fetchAll(db)
            _ = try ClipItem.deleteAll(db, keys: stale.compactMap(\.id))
            return stale
        }
        removed.compactMap(\.imagePath).forEach(images.delete)
        return removed.count
    }

    private static func olderThan(_ cutoff: Date) -> QueryInterfaceRequest<ClipItem> {
        ClipItem.filter(Column("isPinned") == false && Column("lastUsedAt") < cutoff)
    }

    public func markUsed(id: Int64, now: Date = .now) throws {
        try db.write { db in
            try db.execute(
                sql: "UPDATE clipItem SET lastUsedAt = ?, useCount = useCount + 1 WHERE id = ?",
                arguments: [now, id]
            )
        }
    }

    public func setPinned(id: Int64, _ pinned: Bool) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE clipItem SET isPinned = ? WHERE id = ?", arguments: [pinned, id])
        }
        if !pinned { try prune() }
    }

    /// Đặt tên + thư mục cho mục ghim (tự ghim nếu chưa). Chuỗi rỗng → nil.
    public func updatePin(id: Int64, title: String?, folder: String?) throws {
        try db.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return }
            item.title = Self.nonBlank(title)
            item.folder = Self.nonBlank(folder)
            item.isPinned = true
            item.searchText = ClipItem.makeSearchText(plainText: item.plainText, title: item.title, folder: item.folder)
            try item.update(db)
        }
    }

    public func delete(id: Int64) throws {
        let removed = try db.write { db -> ClipItem? in
            guard let item = try ClipItem.fetchOne(db, key: id) else { return nil }
            try item.delete(db)
            return item
        }
        removed?.imagePath.map(images.delete)
    }

    public func clearHistory(keepPinned: Bool = true) throws {
        let removed = try db.write { db -> [ClipItem] in
            let request = keepPinned ? ClipItem.filter(Column("isPinned") == false) : ClipItem.all()
            let items = try request.fetchAll(db)
            try request.deleteAll(db)
            return items
        }
        removed.compactMap(\.imagePath).forEach(images.delete)
    }

    /// Xoá mục chưa ghim cũ nhất khi vượt `historyLimit`.
    public func prune() throws {
        let limit = historyLimit
        let removed = try db.write { db -> [ClipItem] in
            let stale = try ClipItem
                .filter(Column("isPinned") == false)
                .order(Column("lastUsedAt").desc, Column("id").desc)
                .limit(Int.max, offset: limit)
                .fetchAll(db)
            guard !stale.isEmpty else { return [] }
            _ = try ClipItem.deleteAll(db, keys: stale.compactMap(\.id))
            return stale
        }
        removed.compactMap(\.imagePath).forEach(images.delete)
    }

    // MARK: - Helpers

    private static func filtered(
        _ request: QueryInterfaceRequest<ClipItem>, by filter: ClipFilter, frontmostBundleID: String?
    )
        -> QueryInterfaceRequest<ClipItem>
    {
        let recent = [Column("lastUsedAt").desc, Column("id").desc]
        switch filter {
        case .all:
            return request.order(recent)
        case .frontmostApp:
            guard let frontmostBundleID else { return request.none() }
            return request.filter(Column("sourceBundleID") == frontmostBundleID).order(recent)
        case .text:
            return request.filter([ClipKind.text.rawValue, ClipKind.richText.rawValue].contains(Column("kind")))
                .order(recent)
        case .image:
            return request.filter(Column("kind") == ClipKind.image.rawValue).order(recent)
        case .file:
            return request.filter(Column("kind") == ClipKind.file.rawValue).order(recent)
        case .link:
            return request.filter(Column("kind") == ClipKind.url.rawValue).order(recent)
        case .pinned:
            return request.filter(Column("isPinned") == true)
                .order(
                    SQL("folder IS NULL").sqlExpression,
                    Column("folder").collating(.localizedCaseInsensitiveCompare),
                    Column("title").collating(.localizedCaseInsensitiveCompare),
                    Column("lastUsedAt").desc
                )
        }
    }

    /// Token chữ/số giống cách FTS5 unicode61 tách từ.
    static func tokens(in s: String) -> [String] {
        s.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    static func prefixPattern(_ tokens: [String]) -> String {
        tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    private static func escapeLike(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private static func nonBlank(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
