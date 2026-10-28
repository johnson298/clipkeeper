import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Ảnh nguyên một màn hình (pixel gốc) kèm tỉ lệ pixel/điểm.
struct FrozenScreen {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
}

enum ScreenCaptureError: LocalizedError {
    case noPermission
    case displayNotFound
    case noImage

    var errorDescription: String? {
        switch self {
        case .noPermission: "Cần quyền Ghi màn hình."
        case .displayNotFound: "Không tìm thấy màn hình để chụp."
        case .noImage: "Không chụp được ảnh."
        }
    }
}

/// Bọc ScreenCaptureKit: mọi ảnh trả về ở độ phân giải pixel gốc, không chứa cửa sổ của ClipKeeper.
@MainActor
enum ScreenCapturer {
    private static let minWindowSide: CGFloat = 40
    private static let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static func requestPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Màn hình

    /// Chụp mọi màn hình (loại trừ app mình) **song song**, kết quả theo thứ tự `NSScreen.screens`.
    /// Mỗi task con chạy trên main actor (dựng filter/config) nhưng nhả main khi chờ ScreenCaptureKit,
    /// nên các màn hình được chụp đồng thời; chỉ `CGImage` + scale (Sendable) quay về nhóm.
    static func captureScreens() async throws -> [FrozenScreen] {
        let content = try await shareableContent()
        let targets = NSScreen.screens.compactMap { screen in
            display(for: screen, in: content).map { (screen: screen, display: $0) }
        }
        guard !targets.isEmpty else { throw ScreenCaptureError.displayNotFound }
        let captured = try await withThrowingTaskGroup(of: (index: Int, image: CGImage, scale: CGFloat).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask { @MainActor in
                    let frozen = try await capture(screen: target.screen, display: target.display, content: content)
                    return (index, frozen.image, frozen.scale)
                }
            }
            var results: [(index: Int, image: CGImage, scale: CGFloat)] = []
            for try await result in group { results.append(result) }
            return results
        }
        return captured.sorted { $0.index < $1.index }.map { result in
            FrozenScreen(screen: targets[result.index].screen, image: result.image, scale: result.scale)
        }
    }

    /// Chụp màn hình chứa `point` (toạ độ AppKit, như `NSEvent.mouseLocation`); không có thì màn hình chính.
    static func captureScreen(containing point: NSPoint) async throws -> FrozenScreen {
        // NSMouseInRect (không lật) tính cả mép trên của màn hình — `frame.contains` loại điểm y == maxY.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main else {
            throw ScreenCaptureError.displayNotFound
        }
        let content = try await shareableContent()
        guard let display = display(for: screen, in: content) else { throw ScreenCaptureError.displayNotFound }
        return try await capture(screen: screen, display: display, content: content)
    }

    /// Chụp một vùng (điểm, gốc trên-trái theo màn hình) — dùng cho chụp cuộn.
    static func captureRect(_ rect: CGRect, on screen: NSScreen) async throws -> CGImage {
        let content = try await shareableContent()
        guard let display = display(for: screen, in: content) else { throw ScreenCaptureError.displayNotFound }
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications(in: content), exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.showsCursor = false
        return try await image(filter: filter, config: config)
    }

    // MARK: - Cửa sổ

    /// Cửa sổ đang hiện, layer 0, không phải của app mình, đủ lớn — xếp từ trên xuống dưới.
    /// Thứ tự của `SCShareableContent.windows` không được đảm bảo, nên xếp lại theo `CGWindowListCopyWindowInfo`
    /// (tài liệu nói rõ trả về từ trước ra sau); cửa sổ không có trong danh sách đó đi cuối.
    static func shareableWindows() async throws -> [SCWindow] {
        let content = try await shareableContent()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let candidates = content.windows.filter {
            $0.isOnScreen && $0.windowLayer == 0
                && $0.owningApplication?.processID != ownPID
                && $0.frame.width > minWindowSide && $0.frame.height > minWindowSide
        }
        let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var rank: [CGWindowID: Int] = [:]
        for (index, info) in infos.enumerated() {
            if let number = info[kCGWindowNumber as String] as? NSNumber { rank[number.uint32Value] = index }
        }
        return candidates.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element.windowID] ?? Int.max, r = rank[rhs.element.windowID] ?? Int.max
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
    }

    static func captureWindow(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try await image(filter: filter, config: config)
    }

    // MARK: - Nội bộ

    private static func shareableContent() async throws -> SCShareableContent {
        guard hasPermission else { throw ScreenCaptureError.noPermission }
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    private static func display(for screen: NSScreen, in content: SCShareableContent) -> SCDisplay? {
        guard let number = screen.deviceDescription[screenNumberKey] as? NSNumber else { return nil }
        return content.displays.first { $0.displayID == number.uint32Value }
    }

    private static func ownApplications(in content: SCShareableContent) -> [SCRunningApplication] {
        let pid = ProcessInfo.processInfo.processIdentifier
        return content.applications.filter { $0.processID == pid }
    }

    private static func capture(screen: NSScreen, display: SCDisplay, content: SCShareableContent) async throws -> FrozenScreen {
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications(in: content), exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((CGFloat(display.width) * scale).rounded())
        config.height = Int((CGFloat(display.height) * scale).rounded())
        config.showsCursor = false
        let cgImage = try await image(filter: filter, config: config)
        return FrozenScreen(screen: screen, image: cgImage, scale: scale)
    }

    private static func image(filter: SCContentFilter, config: SCStreamConfiguration) async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
