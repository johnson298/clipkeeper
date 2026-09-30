import Foundation
import os

/// Lưu ảnh clipboard thành file PNG riêng, DB chỉ giữ tên file.
public final class ImageStore: @unchecked Sendable {
    private let directory: URL
    private let logger = Logger(subsystem: "com.clipkeeper", category: "images")

    public init(directory: URL) {
        self.directory = directory
    }

    public func save(_ png: Data) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".png"
        try png.write(to: url(for: name), options: .atomic)
        return name
    }

    public func url(for name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    public func delete(_ name: String) {
        let file = url(for: name)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            logger.error("Không xoá được ảnh \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
