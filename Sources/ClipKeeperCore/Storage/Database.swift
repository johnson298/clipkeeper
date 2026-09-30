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

    /// Mở DB tại `url`. Nếu file hỏng: đổi tên thành `.corrupt-<timestamp>` rồi tạo DB mới.
    public static func makeQueue(at url: URL) throws -> (DatabaseQueue, recoveredFromCorruption: Bool) {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            return (try open(url), false)
        } catch {
            logger.error("Không mở được DB, tạo mới: \(error.localizedDescription, privacy: .public)")
            try moveAside(url)
            return (try open(url), true)
        }
    }

    private static func open(_ url: URL) throws -> DatabaseQueue {
        let queue = try DatabaseQueue(path: url.path)
        try queue.read { db in
            _ = try Row.fetchAll(db, sql: "PRAGMA quick_check")
        }
        try migrator.migrate(queue)
        return queue
    }

    private static func moveAside(_ url: URL) throws {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        try fm.moveItem(at: url, to: backup)
        for suffix in ["-wal", "-shm"] {
            let side = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: side.path) {
                try? fm.removeItem(at: side)
            }
        }
    }
}
