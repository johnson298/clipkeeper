import Foundation

/// Thư mục bản quay thô (`~/Library/Caches/ClipKeeper/Recordings/`) và việc dọn bản thô bị bỏ lại.
public enum RawRecordingCache {
    /// Bản thô cũ hơn mức này (giây) bị dọn lúc app khởi động.
    public static let maxAge: TimeInterval = 24 * 60 * 60

    /// Đường dẫn thư mục bản thô (không tự tạo).
    public static func folderURL(fileManager: FileManager = .default) throws -> URL {
        let caches = try fileManager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return caches.appendingPathComponent("ClipKeeper/Recordings", isDirectory: true)
    }

    /// Các file thường trong `folder` có ngày sửa trước `cutoff`. Thư mục chưa có → rỗng.
    public static func staleFiles(in folder: URL, olderThan cutoff: Date,
                                  fileManager: FileManager = .default) throws -> [URL] {
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        let contents = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)
        return contents.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate else { return false }
            return modified < cutoff
        }
    }
}
