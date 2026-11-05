import Foundation

/// Đặt tên file ảnh chụp theo kiểu macOS: "ClipKeeper 2026-10-28 at 14.03.22.png" (đuôi file đổi được cho video).
public enum ScreenshotFileNamer {
    /// Tên file cho thời điểm `date` theo múi giờ `timeZone`.
    public static func fileName(for date: Date, timeZone: TimeZone = .current, fileExtension: String = "png") -> String {
        "\(baseName(for: date, timeZone: timeZone)).\(fileExtension)"
    }

    /// URL chưa tồn tại trong `folder`; trùng tên thì thêm " (2)", " (3)"…
    public static func uniqueURL(in folder: URL, for date: Date, fileExtension: String = "png", fileManager: FileManager = .default) -> URL {
        let base = baseName(for: date, timeZone: .current)
        var url = folder.appendingPathComponent("\(base).\(fileExtension)")
        var counter = 2
        while fileManager.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(counter)).\(fileExtension)")
            counter += 1
        }
        return url
    }

    private static func baseName(for date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "ClipKeeper \(formatter.string(from: date))"
    }
}
