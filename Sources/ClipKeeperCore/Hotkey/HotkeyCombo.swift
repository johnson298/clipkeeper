/// Tổ hợp phím tắt toàn cục (độc lập AppKit/Carbon để test được).
public struct HotkeyCombo: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    /// Virtual key code (kVK_*).
    public var keyCode: UInt32
    public var modifiers: Modifiers
    /// Ký tự hiển thị của phím, ví dụ "V".
    public var key: String

    public init(keyCode: UInt32, modifiers: Modifiers, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// Phải có ⌘, ⌃ hoặc ⌥ để không nuốt phím gõ thường.
    public var isValid: Bool {
        !modifiers.intersection([.command, .control, .option]).isEmpty
    }

    public var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + key
    }

    /// Giá trị modifier cho `RegisterEventHotKey` (cmdKey, shiftKey, optionKey, controlKey).
    public var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if modifiers.contains(.command) { value |= 256 }
        if modifiers.contains(.shift) { value |= 512 }
        if modifiers.contains(.option) { value |= 2048 }
        if modifiers.contains(.control) { value |= 4096 }
        return value
    }
}

public enum HotkeyAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case togglePanel
    case toggleStack
    case pasteNext
    case splitCopy
    // Chụp màn hình — thêm ở cuối: thứ tự = id Carbon.
    case captureScreen
    case captureRegion
    case captureWindow
    case captureText
    case quickCapture
    case scrollingCapture
    // Quay màn hình — thêm ở cuối.
    case recordScreen

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .togglePanel: "Mở lịch sử clipboard"
        case .toggleStack: "Bật/tắt Paste Stack"
        case .pasteNext: "Paste mục kế tiếp trong Stack"
        case .splitCopy: "Split Copy (tách dòng thành nhiều mục)"
        case .captureScreen: "Chụp toàn màn hình"
        case .captureRegion: "Chụp vùng & vẽ"
        case .captureWindow: "Chụp cửa sổ"
        case .captureText: "Chụp chữ (OCR)"
        case .quickCapture: "Chụp vùng nhanh"
        case .scrollingCapture: "Chụp cuộn trang"
        case .recordScreen: "Quay màn hình"
        }
    }

    private static let keyCodeV: UInt32 = 9
    private static let keyCodeC: UInt32 = 8

    public var defaultCombo: HotkeyCombo {
        switch self {
        case .togglePanel: HotkeyCombo(keyCode: Self.keyCodeV, modifiers: [.shift, .command], key: "V")
        case .toggleStack: HotkeyCombo(keyCode: Self.keyCodeV, modifiers: [.control, .shift, .command], key: "V")
        case .pasteNext: HotkeyCombo(keyCode: Self.keyCodeV, modifiers: [.option, .command], key: "V")
        // Không dùng ⌘⇧C: trùng phím Inspect/DevTools của Chrome, Brave.
        case .splitCopy: HotkeyCombo(keyCode: Self.keyCodeC, modifiers: [.control, .shift, .command], key: "C")
        case .captureScreen: Self.optionCommand(18, "1")
        case .captureRegion: Self.optionCommand(19, "2")
        case .captureWindow: Self.optionCommand(20, "3")
        case .captureText: Self.optionCommand(21, "4")
        case .quickCapture: Self.optionCommand(23, "5")
        case .scrollingCapture: Self.optionCommand(22, "6")
        case .recordScreen: Self.optionCommand(26, "7")
        }
    }

    private static func optionCommand(_ keyCode: UInt32, _ key: String) -> HotkeyCombo {
        HotkeyCombo(keyCode: keyCode, modifiers: [.option, .command], key: key)
    }
}
