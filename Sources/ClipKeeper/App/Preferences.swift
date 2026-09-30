import ClipKeeperCore
import Foundation
import Observation

/// Tuỳ chọn người dùng, ghi thẳng vào UserDefaults khi thay đổi.
@MainActor
@Observable
final class Preferences {
    private enum Key {
        static let historyLimit = "historyLimit"
        static let alwaysPlainText = "alwaysPlainText"
        static let playSound = "playSound"
        static let isPaused = "isPaused"
        static let ignoredBundleIDs = "ignoredBundleIDs"
        static let stackOrder = "stackOrder"
        static let hotkeys = "hotkeys"
    }

    static let historyLimitOptions = [200, 500, 1_000, 2_000, 5_000]

    @ObservationIgnored private let defaults: UserDefaults

    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: Key.historyLimit) } }
    var alwaysPlainText: Bool { didSet { defaults.set(alwaysPlainText, forKey: Key.alwaysPlainText) } }
    var playSound: Bool { didSet { defaults.set(playSound, forKey: Key.playSound) } }
    var isPaused: Bool { didSet { defaults.set(isPaused, forKey: Key.isPaused) } }
    var ignoredBundleIDs: [String] { didSet { defaults.set(ignoredBundleIDs, forKey: Key.ignoredBundleIDs) } }
    var stackOrder: PasteStack<ClipItem>.Order {
        didSet { defaults.set(stackOrder.rawValue, forKey: Key.stackOrder) }
    }
    var hotkeys: [HotkeyAction: HotkeyCombo] {
        didSet {
            let encoded = hotkeys.reduce(into: [String: HotkeyCombo]()) { $0[$1.key.rawValue] = $1.value }
            defaults.set(try? JSONEncoder().encode(encoded), forKey: Key.hotkeys)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let limit = defaults.integer(forKey: Key.historyLimit)
        historyLimit = limit > 0 ? limit : ClipStore.defaultHistoryLimit
        alwaysPlainText = defaults.bool(forKey: Key.alwaysPlainText)
        playSound = defaults.bool(forKey: Key.playSound)
        isPaused = defaults.bool(forKey: Key.isPaused)
        ignoredBundleIDs = defaults.stringArray(forKey: Key.ignoredBundleIDs)
            ?? CaptureSettings.defaultIgnored.sorted()
        stackOrder = defaults.string(forKey: Key.stackOrder).flatMap(PasteStack<ClipItem>.Order.init) ?? .fifo
        hotkeys = Self.loadHotkeys(defaults.data(forKey: Key.hotkeys))
    }

    var captureSettings: CaptureSettings {
        CaptureSettings(isPaused: isPaused, ignoredBundleIDs: Set(ignoredBundleIDs))
    }

    func combo(for action: HotkeyAction) -> HotkeyCombo {
        hotkeys[action] ?? action.defaultCombo
    }

    private static func loadHotkeys(_ data: Data?) -> [HotkeyAction: HotkeyCombo] {
        let stored = data.flatMap { try? JSONDecoder().decode([String: HotkeyCombo].self, from: $0) } ?? [:]
        return HotkeyAction.allCases.reduce(into: [:]) { result, action in
            result[action] = stored[action.rawValue] ?? action.defaultCombo
        }
    }
}
