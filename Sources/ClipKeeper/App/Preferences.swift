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
        static let autoDeleteDays = "autoDeleteDays"
        static let openOnAppTab = "openOnAppTab"
        static let screenshotFolder = "screenshotFolder"
        static let watermark = "watermark"
        static let annotationTool = "annotationTool"
        static let annotationColorIndex = "annotationColorIndex"
        static let annotationWidth = "annotationWidth"
        static let recordingFolder = "recordingFolder"
        static let recordingFormat = "recordingFormat"
        static let recordingFPS = "recordingFPS"
        static let recordsSystemAudio = "recordsSystemAudio"
        static let recordsMicrophone = "recordsMicrophone"
        static let showsCamera = "showsCamera"
        static let microphoneDeviceID = "microphoneDeviceID"
        static let cameraDeviceID = "cameraDeviceID"
    }

    static let historyLimitOptions = [200, 500, 1_000, 2_000, 5_000]
    /// 0 = không bao giờ tự xoá theo thời gian.
    static let autoDeleteOptions = [0, 7, 30, 90]
    static let defaultScreenshotFolder = "~/Pictures/ClipKeeper"
    static let defaultRecordingFolder = "~/Movies/ClipKeeper"
    static let recordingFPSOptions = [30, 60]

    @ObservationIgnored private let defaults: UserDefaults

    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: Key.historyLimit) } }
    var alwaysPlainText: Bool { didSet { defaults.set(alwaysPlainText, forKey: Key.alwaysPlainText) } }
    var playSound: Bool { didSet { defaults.set(playSound, forKey: Key.playSound) } }
    var isPaused: Bool { didSet { defaults.set(isPaused, forKey: Key.isPaused) } }
    var ignoredBundleIDs: [String] { didSet { defaults.set(ignoredBundleIDs, forKey: Key.ignoredBundleIDs) } }
    var autoDeleteDays: Int { didSet { defaults.set(autoDeleteDays, forKey: Key.autoDeleteDays) } }
    var openOnAppTab: Bool { didSet { defaults.set(openOnAppTab, forKey: Key.openOnAppTab) } }
    /// Thư mục lưu ảnh chụp (có thể chứa `~`, dùng `screenshotFolderURL` để lấy đường dẫn thật).
    var screenshotFolder: String { didSet { defaults.set(screenshotFolder, forKey: Key.screenshotFolder) } }
    /// Thư mục lưu video quay màn hình (có thể chứa `~`, dùng `recordingFolderURL`).
    var recordingFolder: String { didSet { defaults.set(recordingFolder, forKey: Key.recordingFolder) } }
    var recordingFormat: VideoFormat { didSet { defaults.set(recordingFormat.rawValue, forKey: Key.recordingFormat) } }
    var recordingFPS: Int { didSet { defaults.set(recordingFPS, forKey: Key.recordingFPS) } }
    var recordsSystemAudio: Bool { didSet { defaults.set(recordsSystemAudio, forKey: Key.recordsSystemAudio) } }
    var recordsMicrophone: Bool { didSet { defaults.set(recordsMicrophone, forKey: Key.recordsMicrophone) } }
    var showsCamera: Bool { didSet { defaults.set(showsCamera, forKey: Key.showsCamera) } }
    /// `uniqueID` của AVCaptureDevice; nil = thiết bị mặc định của hệ thống.
    var microphoneDeviceID: String? { didSet { defaults.set(microphoneDeviceID, forKey: Key.microphoneDeviceID) } }
    var cameraDeviceID: String? { didSet { defaults.set(cameraDeviceID, forKey: Key.cameraDeviceID) } }
    var watermark: WatermarkSettings {
        didSet { defaults.set(try? JSONEncoder().encode(watermark), forKey: Key.watermark) }
    }
    var annotationTool: AnnotationTool { didSet { defaults.set(annotationTool.rawValue, forKey: Key.annotationTool) } }
    var annotationColorIndex: Int { didSet { defaults.set(annotationColorIndex, forKey: Key.annotationColorIndex) } }
    var annotationWidth: StrokeWidth { didSet { defaults.set(annotationWidth.rawValue, forKey: Key.annotationWidth) } }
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
        autoDeleteDays = defaults.integer(forKey: Key.autoDeleteDays)
        openOnAppTab = defaults.bool(forKey: Key.openOnAppTab)
        screenshotFolder = defaults.string(forKey: Key.screenshotFolder) ?? Self.defaultScreenshotFolder
        recordingFolder = defaults.string(forKey: Key.recordingFolder) ?? Self.defaultRecordingFolder
        recordingFormat = defaults.string(forKey: Key.recordingFormat).flatMap(VideoFormat.init) ?? .mp4
        let fps = defaults.integer(forKey: Key.recordingFPS)
        recordingFPS = Self.recordingFPSOptions.contains(fps) ? fps : 30
        recordsSystemAudio = defaults.object(forKey: Key.recordsSystemAudio) as? Bool ?? true
        recordsMicrophone = defaults.bool(forKey: Key.recordsMicrophone)
        showsCamera = defaults.bool(forKey: Key.showsCamera)
        microphoneDeviceID = defaults.string(forKey: Key.microphoneDeviceID)
        cameraDeviceID = defaults.string(forKey: Key.cameraDeviceID)
        watermark = defaults.data(forKey: Key.watermark)
            .flatMap { try? JSONDecoder().decode(WatermarkSettings.self, from: $0) } ?? WatermarkSettings()
        annotationTool = defaults.string(forKey: Key.annotationTool).flatMap(AnnotationTool.init) ?? .arrow
        let colorIndex = defaults.integer(forKey: Key.annotationColorIndex)
        annotationColorIndex = RGBAColor.palette.indices.contains(colorIndex) ? colorIndex : 0
        annotationWidth = StrokeWidth(rawValue: defaults.integer(forKey: Key.annotationWidth)) ?? .medium
        stackOrder = defaults.string(forKey: Key.stackOrder).flatMap(PasteStack<ClipItem>.Order.init) ?? .fifo
        hotkeys = Self.loadHotkeys(defaults.data(forKey: Key.hotkeys))
    }

    var captureSettings: CaptureSettings {
        CaptureSettings(isPaused: isPaused, ignoredBundleIDs: Set(ignoredBundleIDs))
    }

    /// Mốc thời gian: mục chưa ghim dùng lần cuối trước mốc này bị xoá (nil = tắt).
    func autoDeleteCutoff(now: Date = .now) -> Date? {
        autoDeleteDays > 0 ? now.addingTimeInterval(-Double(autoDeleteDays) * 86_400) : nil
    }

    var screenshotFolderURL: URL {
        URL(fileURLWithPath: (screenshotFolder as NSString).expandingTildeInPath, isDirectory: true)
    }

    var recordingFolderURL: URL {
        URL(fileURLWithPath: (recordingFolder as NSString).expandingTildeInPath, isDirectory: true)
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
