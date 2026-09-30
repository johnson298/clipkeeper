import Foundation
import GRDB
import os

public enum AppDatabase {
    private static let logger = Logger(subsystem: "com.clipkeeper", category: "database")

    public static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "clipItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("plainText", .text).notNull()
                t.column("richData", .blob)
                t.column("richType", .text)
                t.column("imagePath", .text)
                t.column("imageWidth", .integer)
                t.column("imageHeight", .integer)
                t.column("filePaths", .text).notNull()
                t.column("sourceBundleID", .text)
                t.column("sourceAppName", .text)
                t.column("contentHash", .text).notNull().unique()
                t.column("createdAt", .datetime).notNull()
                t.column("lastUsedAt", .datetime).notNull().indexed()
                t.column("useCount", .integer).notNull().defaults(to: 0)
                t.column("isPinned", .boolean).notNull().defaults(to: false).indexed()
                t.column("title", .text)
                t.column("folder", .text)
                t.column("searchText", .text).notNull()
            }
            try db.create(virtualTable: "clipItem_ft", using: FTS5()) { t in
                t.synchronize(withTable: "clipItem")
                t.column("searchText")
            }
        }
        return migrator
    }

    public static func makeInMemory() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try migrator.migrate(queue)
        return queue
    }

    /// DB hỏng (khác với lỗi tạm thời như bận, thiếu quyền, migration lỗi).
    struct CorruptionError: Error {
        let detail: String
    }

    /// Mở DB tại `url`. Chỉ khi file **thật sự hỏng** mới đổi tên thành `.corrupt-<timestamp>` và tạo DB mới;
    /// mọi lỗi khác được ném ra để giữ nguyên dữ liệu.
    public static func makeQueue(at url: URL) throws -> (DatabaseQueue, recoveredFromCorruption: Bool) {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            return (try open(url), false)
        } catch where isCorruption(error) {
            logger.error("DB hỏng, tạo mới: \(String(describing: error), privacy: .public)")
            try moveAside(url)
            return (try open(url), true)
        }
    }

    static func isCorruption(_ error: Error) -> Bool {
        if error is CorruptionError { return true }
        guard let dbError = error as? DatabaseError else { return false }
        return dbError.resultCode == .SQLITE_CORRUPT || dbError.resultCode == .SQLITE_NOTADB
    }

    private static func open(_ url: URL) throws -> DatabaseQueue {
        let queue = try DatabaseQueue(path: url.path)
        let result = try queue.read { db in
            try String.fetchAll(db, sql: "PRAGMA quick_check")
        }
        guard result == ["ok"] else {
            try queue.close()
            throw CorruptionError(detail: result.prefix(3).joined(separator: "; "))
        }
        try migrator.migrate(queue)
        return queue
    }

    /// Đổi tên DB hỏng cùng các file đi kèm (-wal, -shm, -journal) để có thể khôi phục thủ công.
    private static func moveAside(_ url: URL) throws {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        try fm.moveItem(at: url, to: backup)
        for suffix in ["-wal", "-shm", "-journal"] {
            let side = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: side.path) {
                try fm.moveItem(at: side, to: URL(fileURLWithPath: backup.path + suffix))
            }
        }
    }
}
