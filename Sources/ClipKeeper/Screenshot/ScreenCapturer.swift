import AppKit
import ClipKeeperCore
import CoreGraphics
import ScreenCaptureKit

/// Ảnh nguyên một màn hình (pixel gốc) kèm tỉ lệ pixel/điểm.
struct FrozenScreen {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
}

/// Mọi màn hình đóng băng đặt trên một bàn làm việc chung — vùng chọn ⌥⌘2 vắt qua nhiều màn.
struct DesktopCapture {
    let layout: DesktopLayout
    let screens: [DesktopScreenImage]

    init(_ frozen: [FrozenScreen]) {
        layout = DesktopLayout(screenFrames: frozen.map(\.screen.frame))
        screens = zip(frozen, layout.frames).map { DesktopScreenImage(image: $0.image, scale: $0.scale, frame: $1) }
    }

    func outputScale(for selection: CGRect) -> CGFloat {
        DesktopComposer.outputScale(screens: screens, selection: selection)
    }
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
    /// Filter/config dựng trên main; các lần chụp chạy đồng thời trong task group, chỉ `CGImage` quay về.
    static func captureScreens() async throws -> [FrozenScreen] {
        let content = try await shareableContent()
        let targets = NSScreen.screens.compactMap { screen in
            display(for: screen, in: content).map { (screen: screen, request: displayRequest($0, content: content)) }
        }
        guard !targets.isEmpty else { throw ScreenCaptureError.displayNotFound }
        let images = try await withThrowingTaskGroup(of: (index: Int, image: CGImage).self) { group in
            for (index, target) in targets.enumerated() {
                let request = target.request
                group.addTask { (index, try await request.capture()) }
            }
            var images = [CGImage?](repeating: nil, count: targets.count)
            for try await result in group { images[result.index] = result.image }
            return images
        }
        return zip(targets, images).compactMap { target, image in
            image.map { FrozenScreen(screen: target.screen, image: $0, scale: target.request.scale) }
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
        let request = displayRequest(display, content: content)
        return FrozenScreen(screen: screen, image: try await request.capture(), scale: request.scale)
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

    // MARK: - Quay màn hình

    /// Màn hình cần quay cùng các app cần loại khỏi bản quay (app mình) — để `ScreenRecorder` dựng filter.
    static func recordingTarget(for screen: NSScreen) async throws -> (SCDisplay, [SCRunningApplication]) {
        let content = try await shareableContent()
        guard let display = display(for: screen, in: content) else { throw ScreenCaptureError.displayNotFound }
        return (display, ownApplications(in: content))
    }

    /// Các cửa sổ đang hiện có mã trong `ids` (vd. khung camera của app mình), theo thứ tự `ids`;
    /// mã không còn trên màn hình bị bỏ qua. Chỉ lấy danh sách nội dung một lần cho mọi mã.
    static func shareableWindows(ids: [CGWindowID]) async throws -> [SCWindow] {
        guard !ids.isEmpty else { return [] }
        let windows = try await shareableContent().windows
        return ids.compactMap { id in windows.first { $0.windowID == id } }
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

    /// Yêu cầu chụp nguyên một màn hình ở pixel gốc, loại trừ app mình.
    private static func displayRequest(_ display: SCDisplay, content: SCShareableContent) -> DisplayCaptureRequest {
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications(in: content), exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((CGFloat(display.width) * scale).rounded())
        config.height = Int((CGFloat(display.height) * scale).rounded())
        config.showsCursor = false
        return DisplayCaptureRequest(filter: filter, config: config, scale: scale)
    }

    private static func image(filter: SCContentFilter, config: SCStreamConfiguration) async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

/// Filter + config cho một lần chụp màn hình. `@unchecked Sendable`: dựng xong trên main thì không bị sửa nữa,
/// ScreenCaptureKit chỉ đọc — nên chuyển sang task con để chụp song song là an toàn.
private struct DisplayCaptureRequest: @unchecked Sendable {
    let filter: SCContentFilter
    let config: SCStreamConfiguration
    let scale: CGFloat

    func capture() async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
