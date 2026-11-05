import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("RawRecordingCache")
struct RawRecordingCacheTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RawRecordingCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func makeFile(_ name: String, modified: Date) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        return url
    }

    @Test("chỉ chọn file cũ hơn mốc")
    func selectsOnlyOldFiles() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        let old = try makeFile("old.mov", modified: now.addingTimeInterval(-RawRecordingCache.maxAge - 60))
        _ = try makeFile("new.mov", modified: now.addingTimeInterval(-60))
        let stale = try RawRecordingCache.staleFiles(in: folder, olderThan: now.addingTimeInterval(-RawRecordingCache.maxAge))
        #expect(stale.map { $0.resolvingSymlinksInPath().lastPathComponent } == [old.lastPathComponent])
    }

    @Test("bỏ qua thư mục con")
    func skipsDirectories() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let sub = folder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: sub.path)
        let stale = try RawRecordingCache.staleFiles(in: folder, olderThan: Date())
        #expect(stale.isEmpty)
    }

    @Test("thư mục chưa có thì rỗng")
    func missingFolderIsEmpty() throws {
        try? FileManager.default.removeItem(at: folder)
        let stale = try RawRecordingCache.staleFiles(in: folder, olderThan: Date())
        #expect(stale.isEmpty)
    }

    @Test("thư mục bản thô nằm trong Caches/ClipKeeper/Recordings")
    func folderLocation() throws {
        let url = try RawRecordingCache.folderURL()
        #expect(url.path.hasSuffix("Caches/ClipKeeper/Recordings"))
        try? FileManager.default.removeItem(at: folder)
    }
}
