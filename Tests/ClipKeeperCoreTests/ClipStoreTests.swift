import Foundation
import GRDB
import Testing
@testable import ClipKeeperCore

@Suite("ClipStore")
struct ClipStoreTests {
    let dir: URL
    let images: ImageStore
    let store: ClipStore

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipkeeper-tests-\(UUID().uuidString)")
        images = ImageStore(directory: dir.appendingPathComponent("Images"))
        store = ClipStore(db: try AppDatabase.makeInMemory(), images: images)
    }

    private func textClip(_ text: String, kind: ClipKind = .text) -> CapturedClip {
        CapturedClip(kind: kind, plainText: text, contentHash: "hash-\(kind.rawValue)-\(text)")
    }

    private func imageClip(_ byte: UInt8) -> CapturedClip {
        CapturedClip(kind: .image, plainText: "", png: Data([byte, 1, 2]), imageSize: CGSize(width: 3, height: 4),
                     contentHash: "img-\(byte)")
    }

    private func date(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_000_000 + offset)
    }

    @Test func insertAndListNewestFirst() throws {
        try store.insert(textClip("một"), now: date(0))
        try store.insert(textClip("hai"), now: date(1))
        let items = try store.search("", filter: .all)
        #expect(items.map(\.plainText) == ["hai", "một"])
        #expect(items[0].kind == .text)
        #expect(items[0].useCount == 0)
    }

    @Test func dedupeKeepsPin() throws {
        let first = try store.insert(textClip("địa chỉ"), now: date(0))
        try store.insert(textClip("khác"), now: date(1))
        try store.setPinned(id: first.id!, true)
        let again = try store.insert(textClip("địa chỉ"), now: date(2))
        #expect(again.id == first.id)
        #expect(again.isPinned)
        let items = try store.search("", filter: .all)
        #expect(items.count == 2)
        #expect(items.first?.plainText == "địa chỉ")
    }

    @Test func prunePreservesPinnedAndDeletesImages() throws {
        store.historyLimit = 3
        let pinned = try store.insert(imageClip(0), now: date(0))
        try store.setPinned(id: pinned.id!, true)
        let old = try store.insert(imageClip(1), now: date(1))
        let oldPath = try #require(old.imagePath)
        #expect(FileManager.default.fileExists(atPath: images.url(for: oldPath).path))
        for i in 2...4 {
            try store.insert(imageClip(UInt8(i)), now: date(Double(i)))
        }
        let all = try store.search("", filter: .all)
        #expect(all.count == 4) // 3 chưa ghim + 1 ghim
        #expect(all.contains { $0.id == pinned.id })
        #expect(!all.contains { $0.id == old.id })
        #expect(!FileManager.default.fileExists(atPath: images.url(for: oldPath).path))
        #expect(FileManager.default.fileExists(atPath: images.url(for: pinned.imagePath!).path))
    }

    @Test func searchFoldsVietnamese() throws {
        try store.insert(textClip("ĐỊA CHỈ nhà riêng"), now: date(0))
        try store.insert(textClip("số điện thoại"), now: date(1))
        #expect(try store.search("dia chi", filter: .all).map(\.plainText) == ["ĐỊA CHỈ nhà riêng"])
        #expect(try store.search("Địa", filter: .all).count == 1)
        #expect(try store.search("dien", filter: .all).map(\.plainText) == ["số điện thoại"])
    }

    @Test func searchMatchesPrefix() throws {
        try store.insert(textClip("hello@topid.vn"), now: date(0))
        #expect(try store.search("topi", filter: .all).count == 1)
    }

    @Test func searchFallsBackToSubstring() throws {
        try store.insert(textClip("hello@topid.vn"), now: date(0))
        #expect(try store.search("pid", filter: .all).count == 1)
    }

    @Test(arguments: ["\"", "*", "-", "(", "a\"b", "NOT", "@", "c++", "\"unterminated"])
    func searchWithSpecialCharacters(_ query: String) throws {
        try store.insert(textClip("c++ a\"b (x) @me - NOT *"), now: date(0))
        _ = try store.search(query, filter: .all)
    }

    @Test func searchSpecialCharactersStillFindsLiteral() throws {
        try store.insert(textClip("mail @me now"), now: date(0))
        try store.insert(textClip("không có"), now: date(1))
        #expect(try store.search("@", filter: .all).map(\.plainText) == ["mail @me now"])
    }

    @Test func searchRequiresAllTokens() throws {
        try store.insert(textClip("git commit"), now: date(0))
        try store.insert(textClip("git push"), now: date(1))
        #expect(try store.search("git com", filter: .all).map(\.plainText) == ["git commit"])
    }

    @Test func filtersByKind() throws {
        try store.insert(textClip("plain"), now: date(0))
        try store.insert(textClip("rich", kind: .richText), now: date(1))
        try store.insert(textClip("https://topid.vn", kind: .url), now: date(2))
        try store.insert(imageClip(9), now: date(3))
        #expect(try store.search("", filter: .text).map(\.plainText) == ["rich", "plain"])
        #expect(try store.search("", filter: .link).map(\.plainText) == ["https://topid.vn"])
        #expect(try store.search("", filter: .image).count == 1)
        #expect(try store.search("", filter: .file).isEmpty)
    }

    @Test func pinnedFilterSortsByFolderThenTitle() throws {
        let a = try store.insert(textClip("a"), now: date(0))
        let b = try store.insert(textClip("b"), now: date(1))
        let c = try store.insert(textClip("c"), now: date(2))
        try store.insert(textClip("d"), now: date(3))
        try store.updatePin(id: a.id!, title: "Zeta", folder: "Công việc")
        try store.updatePin(id: b.id!, title: "Alpha", folder: "Công việc")
        try store.updatePin(id: c.id!, title: "Mid", folder: nil)
        let pinned = try store.search("", filter: .pinned)
        #expect(pinned.map(\.plainText) == ["b", "a", "c"])
        #expect(try store.folders() == ["Công việc"])
    }

    @Test func updatePinMakesTitleSearchable() throws {
        let a = try store.insert(textClip("123 Lê Lợi"), now: date(0))
        try store.updatePin(id: a.id!, title: "Địa chỉ nhà", folder: "Cá nhân")
        let found = try store.search("dia chi nha", filter: .all)
        #expect(found.first?.id == a.id)
        #expect(found.first?.isPinned == true)
        #expect(try store.search("ca nhan", filter: .all).count == 1)
    }

    @Test func blankTitleAndFolderStoredAsNil() throws {
        let a = try store.insert(textClip("x"), now: date(0))
        try store.updatePin(id: a.id!, title: "  ", folder: "")
        let item = try #require(try store.item(id: a.id!))
        #expect(item.title == nil)
        #expect(item.folder == nil)
        #expect(try store.folders().isEmpty)
    }

    @Test func markUsedMovesToTopAndCounts() throws {
        let a = try store.insert(textClip("a"), now: date(0))
        try store.insert(textClip("b"), now: date(1))
        try store.markUsed(id: a.id!, now: date(2))
        let items = try store.search("", filter: .all)
        #expect(items.first?.id == a.id)
        #expect(items.first?.useCount == 1)
    }

    @Test func clearHistoryKeepsPinned() throws {
        let a = try store.insert(textClip("a"), now: date(0))
        let img = try store.insert(imageClip(3), now: date(1))
        try store.setPinned(id: a.id!, true)
        try store.clearHistory(keepPinned: true)
        #expect(try store.search("", filter: .all).map(\.id) == [a.id])
        #expect(!FileManager.default.fileExists(atPath: images.url(for: img.imagePath!).path))
    }

    @Test func deleteRemovesRowAndImage() throws {
        let img = try store.insert(imageClip(5), now: date(0))
        try store.delete(id: img.id!)
        #expect(try store.item(id: img.id!) == nil)
        #expect(!FileManager.default.fileExists(atPath: images.url(for: img.imagePath!).path))
    }

    @Test func unpinningTriggersPrune() throws {
        store.historyLimit = 1
        let a = try store.insert(textClip("a"), now: date(0))
        try store.setPinned(id: a.id!, true)
        try store.insert(textClip("b"), now: date(1))
        try store.setPinned(id: a.id!, false)
        #expect(try store.search("", filter: .all).map(\.plainText) == ["b"])
    }

    @Test func storesFilesAndImageSize() throws {
        let clip = CapturedClip(kind: .file, plainText: "a.pdf", filePaths: ["/tmp/a.pdf"], contentHash: "f")
        let item = try store.insert(clip, now: date(0))
        #expect(try store.item(id: item.id!)?.filePaths == ["/tmp/a.pdf"])
        let img = try store.insert(imageClip(7), now: date(1))
        #expect(img.imageWidth == 3)
        #expect(img.imageHeight == 4)
    }

    @Test func corruptDatabaseIsMovedAsideAndRecreated() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clips.sqlite")
        try Data("this is not a sqlite database at all, just garbage bytes....".utf8).write(to: file)
        let (queue, recovered) = try AppDatabase.makeQueue(at: file)
        #expect(recovered)
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("clips.sqlite.corrupt-") }
        #expect(backups.count == 1)
        let fresh = ClipStore(db: queue, images: images)
        try fresh.insert(textClip("ok"), now: date(0))
        #expect(try fresh.search("", filter: .all).count == 1)
    }

    @Test func nonCorruptionErrorIsRethrownAndFileKept() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clips.sqlite")
        // DB hợp lệ nhưng migration sẽ lỗi (bảng đã tồn tại với schema khác).
        let queue = try DatabaseQueue(path: file.path)
        try queue.write { try $0.execute(sql: "CREATE TABLE clipItem (x TEXT); INSERT INTO clipItem VALUES ('giữ lại')") }
        try queue.close()
        #expect(throws: (any Error).self) { _ = try AppDatabase.makeQueue(at: file) }
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".corrupt-") }
        #expect(backups.isEmpty)
        let check = try DatabaseQueue(path: file.path)
        #expect(try check.read { try String.fetchOne($0, sql: "SELECT x FROM clipItem") } == "giữ lại")
    }

    @Test func corruptPagesDetectedByQuickCheck() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clips.sqlite")
        do {
            let (queue, _) = try AppDatabase.makeQueue(at: file)
            let store = ClipStore(db: queue, images: images)
            for i in 0..<400 {
                try store.insert(textClip(String(repeating: "nội dung \(i) ", count: 40)), now: date(Double(i)))
            }
            try queue.close()
        }
        // Ghi rác vào giữa file (giữ nguyên header) để hỏng các trang dữ liệu.
        let handle = try FileHandle(forUpdating: file)
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size / 2)
        handle.write(Data(repeating: 0xAB, count: 16_384))
        try handle.close()
        let (_, recovered) = try AppDatabase.makeQueue(at: file)
        #expect(recovered)
    }

    @Test func sideFilesMovedWithCorruptDatabase() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clips.sqlite")
        try Data("this is not a sqlite database at all, just garbage bytes....".utf8).write(to: file)
        try Data("journal".utf8).write(to: URL(fileURLWithPath: file.path + "-journal"))
        _ = try AppDatabase.makeQueue(at: file)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!names.contains("clips.sqlite-journal"))
    }

    @Test func concurrentInsertsOfSameContentDoNotFail() throws {
        let failures = LockedCounter()
        DispatchQueue.concurrentPerform(iterations: 40) { _ in
            do { try store.insert(textClip("cùng nội dung")) } catch { failures.increment() }
        }
        #expect(failures.value == 0)
        #expect(try store.search("", filter: .all).count == 1)
    }

    // MARK: - Sửa nội dung

    @Test func updateContentChangesTextAndSearch() throws {
        let a = try store.insert(textClip("cũ"), now: date(0))
        let updated = try store.updateContent(id: a.id!, text: "nội dung mới")
        #expect(updated.plainText == "nội dung mới")
        #expect(updated.id == a.id)
        #expect(try store.search("noi dung moi", filter: .all).map(\.id) == [a.id])
        #expect(try store.search("cu", filter: .all).isEmpty)
    }

    @Test func updateContentRecomputesHashForDedupe() throws {
        let a = try store.insert(textClip("cũ"), now: date(0))
        try store.updateContent(id: a.id!, text: "mới")
        let again = try store.insert(CapturePolicy.textClip("mới"), now: date(1))
        #expect(again.id == a.id)
        #expect(try store.search("", filter: .all).count == 1)
    }

    @Test func updateContentDetectsURLAndDropsRichData() throws {
        let rich = CapturedClip(kind: .richText, plainText: "x", richData: Data([1]), richType: "public.rtf", contentHash: "r")
        let a = try store.insert(rich, now: date(0))
        let updated = try store.updateContent(id: a.id!, text: "https://topid.vn")
        #expect(updated.kind == .url)
        #expect(updated.richData == nil)
        #expect(updated.richType == nil)
    }

    @Test func updateContentMergesWithExistingDuplicate() throws {
        let dup = try store.insert(CapturePolicy.textClip("trùng"), now: date(0))
        try store.updatePin(id: dup.id!, title: "Ghim cũ", folder: "F")
        let a = try store.insert(textClip("khác"), now: date(1))
        let updated = try store.updateContent(id: a.id!, text: "trùng")
        #expect(updated.id == a.id)
        #expect(updated.isPinned)
        #expect(updated.title == "Ghim cũ")
        #expect(updated.folder == "F")
        #expect(try store.item(id: dup.id!) == nil)
        #expect(try store.search("", filter: .all).count == 1)
    }

    @Test func updateContentWithSameTextKeepsRichData() throws {
        let rich = CapturedClip(kind: .richText, plainText: "x", richData: Data([1]), richType: "public.rtf", contentHash: "r")
        let a = try store.insert(rich, now: date(0))
        let updated = try store.updateContent(id: a.id!, text: "x")
        #expect(updated.kind == .richText)
        #expect(updated.richData == Data([1]))
    }

    @Test func updateContentRejectsImagesAndBlankText() throws {
        let img = try store.insert(imageClip(1), now: date(0))
        #expect(throws: ClipStoreError.notEditable) { try store.updateContent(id: img.id!, text: "x") }
        let a = try store.insert(textClip("a"), now: date(1))
        #expect(throws: ClipStoreError.emptyContent) { try store.updateContent(id: a.id!, text: "  \n ") }
        #expect(throws: ClipStoreError.notFound) { try store.updateContent(id: 9_999, text: "x") }
    }

    // MARK: - Tạo mục ghim

    @Test func createPinnedStoresTitledSearchableSnippet() throws {
        let item = try store.createPinned(text: "STK 0123456789\nVietcombank", title: " VCB ", folder: "Ngân hàng", now: date(0))
        #expect(item.id != nil)
        #expect(item.isPinned)
        #expect(item.kind == .text)
        #expect(item.title == "VCB")
        #expect(item.folder == "Ngân hàng")
        #expect(item.sourceAppName == nil)
        #expect(try store.search("ngan hang", filter: .pinned).map(\.id) == [item.id])
    }

    @Test func createPinnedDetectsURLAndStoresBlankAsNil() throws {
        let item = try store.createPinned(text: "https://topid.vn", title: "", folder: "  ", now: date(0))
        #expect(item.kind == .url)
        #expect(item.title == nil)
        #expect(item.folder == nil)
    }

    @Test func createPinnedRejectsBlankText() {
        #expect(throws: ClipStoreError.emptyContent) { try store.createPinned(text: " \n ", title: "x", folder: nil) }
    }

    @Test func createPinnedReusesDuplicateInsteadOfAddingRow() throws {
        let existing = try store.insert(CapturePolicy.textClip("trùng"), now: date(0))
        try store.updatePin(id: existing.id!, title: "Cũ", folder: "F")
        try store.setPinned(id: existing.id!, false)
        let item = try store.createPinned(text: "trùng", title: "Mới", folder: "", now: date(5))
        #expect(item.id == existing.id)
        #expect(item.isPinned)
        #expect(item.title == "Mới")
        #expect(item.folder == "F")
        #expect(item.lastUsedAt == date(5))
        #expect(try store.search("", filter: .all).count == 1)
    }

    // MARK: - Dọn theo thời gian

    @Test func pruneOlderThanKeepsPinnedAndRecent() throws {
        let old = try store.insert(imageClip(1), now: date(0))
        let oldPinned = try store.insert(textClip("ghim"), now: date(0))
        try store.setPinned(id: oldPinned.id!, true)
        try store.insert(textClip("mới"), now: date(100))
        #expect(try store.countOlderThan(date(50)) == 1)
        let removed = try store.pruneOlderThan(date(50))
        #expect(removed == 1)
        #expect(try store.item(id: old.id!) == nil)
        #expect(!FileManager.default.fileExists(atPath: images.url(for: old.imagePath!).path))
        #expect(try store.search("", filter: .all).count == 2)
    }

    @Test func unpinnedCountIgnoresPinned() throws {
        let a = try store.insert(textClip("a"), now: date(0))
        try store.insert(textClip("b"), now: date(1))
        try store.setPinned(id: a.id!, true)
        #expect(try store.unpinnedCount() == 1)
    }

    // MARK: - Theo app

    @Test func frontmostAppFilterMatchesSourceBundle() throws {
        try store.insert(CapturePolicy.textClip("từ code", sourceBundleID: "com.microsoft.VSCode"), now: date(0))
        try store.insert(CapturePolicy.textClip("từ chrome", sourceBundleID: "com.google.Chrome"), now: date(1))
        let items = try store.search("", filter: .frontmostApp, frontmostBundleID: "com.microsoft.VSCode")
        #expect(items.map(\.plainText) == ["từ code"])
        #expect(try store.search("chrome", filter: .frontmostApp, frontmostBundleID: "com.microsoft.VSCode").isEmpty)
        try store.insert(CapturePolicy.textClip("không nguồn"), now: date(2))
        #expect(try store.search("", filter: .frontmostApp, frontmostBundleID: nil).isEmpty)
    }

    @Test func healthyDatabaseIsNotRecovered() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clips.sqlite")
        _ = try AppDatabase.makeQueue(at: file)
        let (_, recovered) = try AppDatabase.makeQueue(at: file)
        #expect(!recovered)
    }
}

final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
