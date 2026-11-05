# Screen Recording Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** ⌥⌘7 quay vùng / cửa sổ / toàn màn hình kèm tiếng máy, mic, camera; dừng → cửa sổ xem lại để cắt, chia đoạn, tăng tốc, crop; lưu MP4/MOV/GIF.

**Architecture:** Logic thuần + xuất video (AVFoundation) nằm trong `ClipKeeperCore` để test được bằng video tổng hợp. Ghi màn hình (ScreenCaptureKit `SCStream` → `AVAssetWriter`, macOS 15+), giao diện chuẩn bị/HUD/camera và cửa sổ sửa nằm trong target app `ClipKeeper`. Luồng chuẩn bị tái dùng lớp phủ chọn vùng và bộ chọn cửa sổ của tính năng chụp màn hình.

**Tech Stack:** Swift 6, SwiftPM, AppKit + SwiftUI, ScreenCaptureKit, AVFoundation, AVKit, ImageIO, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-05-screen-recording-design.md`

## Global Constraints

- App vẫn build và chạy trên macOS 14 (`Package.swift` `.macOS(.v14)`); mọi API quay dùng `@available(macOS 15.0, *)`; macOS 14 bấm ⌥⌘7 → toast "Quay màn hình cần macOS 15 trở lên".
- Không thêm dependency ngoài; chỉ framework hệ thống.
- Chú thích code và chuỗi UI bằng tiếng Việt, cùng phong cách file xung quanh.
- Logic thuần có test Swift Testing trong `Tests/ClipKeeperCoreTests` (`@Suite`, `@Test("mô tả tiếng Việt")`, `#expect`).
- Cửa sổ/HUD/viền/đếm ngược của ClipKeeper không vào video; **khung camera thì có**.
- File xuất có **đúng một** track âm thanh (đã trộn) hoặc không có track âm thanh nào.
- Ghi ở pixel gốc của màn hình; H.264; mặc định 30 fps, tuỳ chọn 60.
- Thư mục lưu mặc định `~/Movies/ClipKeeper`; bản thô ở `~/Library/Caches/ClipKeeper/Recordings/`.
- Tên file kiểu `ClipKeeper 2026-11-05 at 10.30.12.mp4`, trùng thêm " (2)".
- Mỗi task: `swift build` không cảnh báo mới, `swift test` xanh, commit conventional (`feat:`, `test:`…) kết thúc bằng dòng `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Không push.

## Review Focus

1. Quay có bật cả mic và tiếng máy → file xuất chỉ có **một** track âm thanh nghe được cả hai (Task 3 test `twoAudioTracksMixIntoOne`).
2. Tạm dừng rồi tiếp tục → video liền mạch, không khoảng đen/đứng hình, tiếng không lệch (Task 1 test `RecordingClock`, Task 5 dùng nó cho cả video lẫn audio).
3. Xoá hết các đoạn / cắt còn quá ngắn → nút Lưu bị tắt, không xuất file rỗng (Task 1 `removingEverythingLeavesNothingToSave`; Task 9 tắt nút theo `isEmpty`).
4. Crop với kích thước lẻ → H.264 cần cạnh chẵn, không lỗi xuất (Task 1 `cropSnapsToEvenPixels`; Task 3 `cropChangesRenderSize`).
5. Bị từ chối quyền mic/camera hoặc luồng tự dừng giữa chừng → không mất phần đã quay, nút tự tắt (Task 4 `MediaPermissions`, Task 7 xử lý `onUnexpectedStop`).

---

### Task 1: Mô hình chỉnh sửa + đồng hồ tạm dừng (Core)

**Files:**
- Create: `Sources/ClipKeeperCore/Recording/RecordingEdit.swift`
- Create: `Sources/ClipKeeperCore/Recording/RecordingClock.swift`
- Test: `Tests/ClipKeeperCoreTests/RecordingEditTests.swift`, `Tests/ClipKeeperCoreTests/RecordingClockTests.swift`

**Interfaces — Produces:**
```swift
public enum PlaybackSpeed: Double, CaseIterable, Codable, Sendable {
    case normal = 1, oneAndHalf = 1.5, double = 2, quadruple = 4
    public var title: String // "1×", "1.5×", "2×", "4×"
}
public struct RecordingSegment: Equatable, Sendable {
    public var start: Double; public var end: Double   // giây, theo bản thô
    public var isRemoved: Bool; public var speed: PlaybackSpeed
}
/// Một phần giữ lại để xuất: [sourceStart, sourceEnd) phát ở `speed`.
public struct ExportPiece: Equatable, Sendable { public let sourceStart: Double; public let sourceEnd: Double; public let speed: PlaybackSpeed }
public struct RecordingEdit: Equatable, Sendable {
    public static let minimumDuration: Double = 0.1      // ngắn hơn coi như rỗng
    public static let minimumCropSide: CGFloat = 16
    public let sourceDuration: Double
    public let videoSize: CGSize                          // pixel
    public private(set) var segments: [RecordingSegment]  // liền nhau, phủ [0, sourceDuration]
    public private(set) var trimStart: Double
    public private(set) var trimEnd: Double
    public private(set) var crop: CGRect?                 // pixel, gốc trên-trái; nil = nguyên khung
    public init(sourceDuration: Double, videoSize: CGSize)
    @discardableResult public mutating func split(at time: Double) -> Bool
    public mutating func setRemoved(_ isRemoved: Bool, segmentAt index: Int)
    public mutating func setSpeed(_ speed: PlaybackSpeed, segmentAt index: Int)
    public mutating func setTrim(start: Double, end: Double)
    public mutating func setCrop(_ rect: CGRect?)
    public func segmentIndex(at time: Double) -> Int?
    public var pieces: [ExportPiece]
    public var outputDuration: Double
    public var isEmpty: Bool                              // outputDuration < minimumDuration
    public func outputTime(forSource time: Double) -> Double?   // nil nếu thời điểm bị cắt/xoá
    public func sourceTime(forOutput time: Double) -> Double
    public var outputSize: CGSize                         // crop?.size ?? videoSize
}
public struct RecordingClock: Sendable {
    public init()
    public var isPaused: Bool
    public mutating func pause(at time: Double)
    public mutating func resume(at time: Double)
    /// Mốc thời gian mẫu sau khi trừ mọi khoảng tạm dừng trước nó; nil nếu mẫu rơi vào lúc đang dừng.
    public func adjusted(_ time: Double) -> Double?
    /// Thời gian đã quay thật (trừ tạm dừng) tính từ `start` tới `now`.
    public func elapsed(from start: Double, to now: Double) -> Double
}
```

Quy tắc: `split` bỏ qua (trả false) nếu cách ranh giới đoạn hiện có < 0.05 s hoặc ngoài `[trimStart, trimEnd]`; đoạn mới thừa hưởng `isRemoved`/`speed` của đoạn bị chia. `setTrim` kẹp vào `[0, sourceDuration]` và giữ `end - start >= minimumDuration`. `pieces` = giao của từng đoạn không bị xoá với `[trimStart, trimEnd)`, theo thứ tự, bỏ mảnh rỗng. `setCrop` kẹp vào khung video, làm tròn gốc xuống và cạnh xuống số **chẵn**; cạnh < `minimumCropSide` hoặc bằng nguyên khung → `nil`.

- [ ] **Step 1: Viết test (RED)** — `@Suite("RecordingEdit")`:
  - `freshEditKeepsWholeClip`: `RecordingEdit(sourceDuration: 10, videoSize: 1920×1080)` → `pieces == [ExportPiece(0, 10, .normal)]`, `outputDuration == 10`, `outputSize == 1920×1080`.
  - `splitCreatesTwoSegments`: split(at: 4) → 2 đoạn `[0,4]`, `[4,10]`; split(at: 4.02) trả `false`.
  - `removingMiddleSegmentSkipsIt`: split 3 và 6, `setRemoved(true, segmentAt: 1)` → pieces `[(0,3),(6,10)]`, `outputDuration == 7`, `outputTime(forSource: 4) == nil`, `outputTime(forSource: 7) == 4`, `sourceTime(forOutput: 4) == 7`.
  - `doubleSpeedHalvesSegment`: split 5, `setSpeed(.double, segmentAt: 1)` → `outputDuration == 7.5`, `outputTime(forSource: 9) == 7`.
  - `trimClipsPieces`: `setTrim(start: 1, end: 8)` → pieces `[(1,8)]`; `setTrim(start: 5, end: 5.01)` → `trimEnd - trimStart >= 0.1`.
  - `removingEverythingLeavesNothingToSave`: `setRemoved(true, 0)` → `isEmpty == true`, `pieces.isEmpty`.
  - `cropSnapsToEvenPixels`: `setCrop(CGRect(x: 10.6, y: 3.2, width: 101, height: 57))` → `crop == CGRect(x: 10, y: 3, width: 100, height: 56)`; `setCrop(CGRect(x: -50, y: 0, width: 100, height: 100))` kẹp `x == 0, width == 50`; `setCrop(full frame)` → nil; `setCrop(10×10)` → nil; `outputSize` theo crop.
  
  `@Suite("RecordingClock")`:
  - `noPauseKeepsTimes`: `adjusted(3) == 3`, `elapsed(from: 0, to: 5) == 5`.
  - `pausedIntervalIsRemoved`: pause(at: 2), resume(at: 5) → `adjusted(1) == 1`, `adjusted(3) == nil`, `adjusted(6) == 3`, `elapsed(from: 0, to: 7) == 4`.
  - `whilePausedDropsSamples`: pause(at: 2) → `isPaused`, `adjusted(4) == nil`, `elapsed(from: 0, to: 10) == 2`.
- [ ] **Step 2:** `swift test --filter "RecordingEdit|RecordingClock"` → FAIL (chưa có kiểu).
- [ ] **Step 3:** Cài đặt hai file theo Interfaces + quy tắc trên.
- [ ] **Step 4:** Chạy lại → PASS; `swift test` toàn bộ xanh.
- [ ] **Step 5:** Commit `feat: add recording edit model and pause clock`.

### Task 2: Đặt tên file, kế hoạch GIF, vị trí khung camera (Core)

**Files:**
- Modify: `Sources/ClipKeeperCore/Screenshot/ScreenshotFileNamer.swift`
- Create: `Sources/ClipKeeperCore/Recording/RecordingLayout.swift`
- Test: `Tests/ClipKeeperCoreTests/RecordingLayoutTests.swift` (+ test namer thêm vào file test có sẵn nếu có, không thì vào file này)

**Interfaces — Produces:**
```swift
// ScreenshotFileNamer: thêm tham số, mặc định giữ hành vi cũ
public static func fileName(for date: Date, timeZone: TimeZone = .current, fileExtension: String = "png") -> String
public static func uniqueURL(in folder: URL, for date: Date, fileExtension: String = "png", fileManager: FileManager = .default) -> URL

public enum VideoFormat: String, CaseIterable, Codable, Sendable {
    case mp4, mov, gif
    public var title: String          // "MP4", "MOV", "GIF"
    public var fileExtension: String  // "mp4", "mov", "gif"
}
public enum GifPlan {
    public static let framesPerSecond: Double = 12
    public static let maxSide: CGFloat = 960
    /// Thời điểm (giây, theo video đã sửa) của từng khung: 0, 1/12, 2/12… < duration.
    public static func frameTimes(duration: Double) -> [Double]
    /// Thu nhỏ giữ tỉ lệ để cạnh dài <= maxSide; không phóng to; làm tròn pixel.
    public static func outputSize(for size: CGSize) -> CGSize
}
public enum CameraBubblePlacement {
    public static let diameter: CGFloat = 180
    public static let margin: CGFloat = 24
    public static let minimumDiameter: CGFloat = 60
    /// Khung tròn ở góc phải dưới của `region` (toạ độ Cocoa, gốc dưới-trái), cách mép `margin`.
    /// Vùng quá nhỏ: đường kính = max(minimumDiameter, 0.4 × cạnh ngắn), vẫn nằm trong vùng nếu được.
    public static func frame(in region: CGRect) -> CGRect
}
```

- [ ] **Step 1: Test (RED)**:
  - `videoFileNameUsesExtension`: `fileName(for: date, timeZone: UTC, fileExtension: "mp4")` kết thúc bằng ".mp4", phần đầu y hệt bản png.
  - `uniqueURLAddsCounterPerExtension`: thư mục tạm có sẵn "X.mp4" → URL mới có " (2).mp4"; một "X.png" có sẵn không làm .mp4 bị đánh số.
  - `videoFormatTitles`: `VideoFormat.allCases.map(\.title) == ["MP4", "MOV", "GIF"]`.
  - `gifFrameTimes`: `frameTimes(duration: 1).count == 12`, phần tử đầu 0, cuối < 1; `frameTimes(duration: 0).isEmpty`.
  - `gifOutputSize`: 1920×1080 → 960×540; 400×300 → 400×300; 1080×1920 → 540×960.
  - `cameraBubbleBottomRight`: region (0,0,1000,800) → `CGRect(x: 796, y: 24, width: 180, height: 180)`.
  - `cameraBubbleShrinksInSmallRegion`: region (100,100,200,150) → đường kính 60, khung nằm trọn trong region.
- [ ] **Step 2:** chạy → FAIL. **Step 3:** cài đặt. **Step 4:** PASS + toàn bộ xanh.
- [ ] **Step 5:** Commit `feat: add video naming, gif plan and camera placement`.

### Task 3: Xuất video theo bản sửa (Core, AVFoundation)

**Files:**
- Create: `Sources/ClipKeeperCore/Recording/VideoExporter.swift`
- Test: `Tests/ClipKeeperCoreTests/VideoExporterTests.swift` (+ helper tạo video tổng hợp trong cùng file)

**Interfaces — Consumes:** `RecordingEdit`, `ExportPiece`, `VideoFormat`, `GifPlan` (Task 1–2).
**Produces:**
```swift
public enum VideoExportError: LocalizedError, Equatable { case nothingToExport, noVideoTrack, cannotCreateSession, failed(String), cancelled }
public struct VideoPreview: @unchecked Sendable {     // composition + videoComposition đã áp dụng cắt/tốc độ/crop
    public let composition: AVComposition
    public let videoComposition: AVVideoComposition?  // nil khi không crop
}
public enum VideoExporter {
    /// Ghép các `pieces` của `edit` (insertTimeRange + scaleTimeRange) cho video và MỌI track âm thanh nguồn; crop qua videoComposition.
    public static func makePreview(asset: AVAsset, edit: RecordingEdit) async throws -> VideoPreview
    /// Xuất ra `url` theo `format`; `progress` 0…1 gọi từ luồng bất kỳ. Huỷ Task → ném `.cancelled` và xoá file dở.
    public static func export(asset: AVAsset, edit: RecordingEdit, format: VideoFormat, to url: URL,
                              progress: @escaping @Sendable (Double) -> Void) async throws
}
```
Cách làm: MP4/MOV dùng `AVAssetExportSession` preset `AVAssetExportPresetHighestQuality`, `outputFileType` `.mp4`/`.mov`, `audioTimePitchAlgorithm = .spectral`, `videoComposition` khi crop. GIF dùng `AVAssetImageGenerator` trên composition (+ videoComposition), `maximumSize = GifPlan.outputSize`, tolerance nhỏ, ghi `CGImageDestination` kiểu GIF, delay `1/12`, `LoopCount 0`. Nếu export session **không** trộn các track âm thanh thành một (test dưới sẽ cho biết), trộn bằng cách xuất audio qua `AVAssetReaderAudioMixOutput` + `AVAssetWriter` (hoặc tương đương) — bất biến cần giữ là output có ≤ 1 track âm thanh.

Helper test: `makeSampleVideo(duration: 2, size: 64×48, audioTracks: Int) -> URL` dùng `AVAssetWriter` ghi khung 10 fps: góc trên-trái 32×24 **đỏ**, phần còn lại **xanh lá** ở giây đầu; giây sau toàn **xanh dương**; mỗi track âm thanh là PCM sine 440 Hz 48 kHz mono (AAC khi ghi).

- [ ] **Step 1: Test (RED)** `@Suite("VideoExporter")` (mỗi test xuất vào thư mục tạm riêng, dọn sau):
  - `exportWithoutEditsKeepsDurationAndSize`: MP4 → duration ≈ 2.0 (±0.15), track video 64×48.
  - `removedMiddleShortensVideo`: split 0.5 & 1.5, xoá đoạn giữa → ≈ 1.0.
  - `doubleSpeedHalvesDuration`: speed `.double` cả clip → ≈ 1.0.
  - `cropChangesRenderSize`: crop (0,0,32,24) → kích thước 32×24; khung ở t=0.2 có pixel giữa màu đỏ (R > 200, G < 60).
  - `twoAudioTracksMixIntoOne`: nguồn 2 track âm thanh → output đúng 1 track âm thanh.
  - `silentSourceHasNoAudioTrack`: nguồn 0 track âm thanh → output 0 track.
  - `movUsesQuickTimeContainer`: format `.mov` → file đọc được, `AVURLAsset` tải được track video (đuôi .mov).
  - `gifHasTwelveFramesPerSecond`: GIF của clip 2 s → `CGImageSourceGetCount == 24`, kích thước 64×48.
  - `emptyEditThrows`: xoá hết → `#expect(throws: VideoExportError.nothingToExport)`.
- [ ] **Step 2:** FAIL. **Step 3:** cài đặt. **Step 4:** PASS + toàn bộ xanh (ghi chú: test chạy thật AVFoundation, có thể vài giây).
- [ ] **Step 5:** Commit `feat: export edited recordings to mp4, mov and gif`.

### Task 4: Phím tắt, tuỳ chọn, quyền, tab Cài đặt

**Files:**
- Modify: `Sources/ClipKeeperCore/Hotkey/HotkeyCombo.swift` (thêm `case recordScreen` **ở cuối**, title "Quay màn hình", mặc định `optionCommand(26, "7")`)
- Modify: `Sources/ClipKeeper/App/Preferences.swift`
- Modify: `Sources/ClipKeeper/App/AppModel.swift` (`perform`: `.recordScreen` → `performCapture`)
- Modify: `Sources/ClipKeeper/Screenshot/CaptureCoordinator.swift` (`run`: `.recordScreen` → tạm thời toast "Quay màn hình cần macOS 15 trở lên" nếu `#unavailable(macOS 15)`, ngược lại gọi `startRecording()` rỗng — Task 7 điền)
- Create: `Sources/ClipKeeper/Recording/MediaPermissions.swift`
- Create: `Sources/ClipKeeper/UI/RecordingSettingsView.swift`
- Modify: `Sources/ClipKeeper/UI/SettingsView.swift` (tab "Quay màn hình", symbol `record.circle`, sau "Chụp màn hình"; thêm hai mục Micro, Camera vào `PermissionSettings` cùng kiểu mục "Ghi màn hình")
- Modify: `Resources/Info.plist` (`NSMicrophoneUsageDescription`: "ClipKeeper thu tiếng mic khi bạn quay màn hình có thuyết minh.", `NSCameraUsageDescription`: "ClipKeeper hiện khung camera quay mặt bạn trong video quay màn hình.")
- Test: thêm vào test có sẵn của HotkeyAction (nếu có) hoặc `RecordingLayoutTests`: `recordScreenDefaultsToOptionCommand7` (keyCode 26, modifiers ⌥⌘, key "7"; là phần tử cuối của `allCases`).

**Interfaces — Produces:**
```swift
// Preferences (cùng mẫu didSet → UserDefaults)
static let defaultRecordingFolder = "~/Movies/ClipKeeper"
static let recordingFPSOptions = [30, 60]
var recordingFolder: String; var recordingFolderURL: URL
var recordingFormat: VideoFormat          // mặc định .mp4
var recordingFPS: Int                     // mặc định 30
var recordsSystemAudio: Bool              // mặc định true (lần đầu)
var recordsMicrophone: Bool               // mặc định false
var showsCamera: Bool                     // mặc định false

@MainActor enum MediaPermissions {
    enum Kind { case microphone, camera }
    static func isAuthorized(_ kind: Kind) -> Bool
    /// Chưa hỏi → hỏi hệ thống; đã từ chối → false ngay.
    static func request(_ kind: Kind) async -> Bool
    static func openSettings(_ kind: Kind)   // x-apple.systempreferences:…?Privacy_Microphone / Privacy_Camera
}
```
`RecordingSettingsView`: thư mục lưu (Chọn… / Mở — cùng mẫu `ScreenshotSettings`), Picker định dạng mặc định, Picker 30/60 fps, dòng chú thích "Cần macOS 15 trở lên" khi `#unavailable`.

- [ ] Step 1: test hotkey (RED) → Step 2 FAIL → Step 3 cài đặt toàn bộ → Step 4 `swift build` sạch + `swift test` xanh; `./build.sh` đóng gói được, `plutil -lint ClipKeeper.app/Contents/Info.plist` OK.
- [ ] Step 5: Commit `feat: add recording hotkey, preferences and settings tab`.

### Task 5: Bộ ghi màn hình (SCStream → AVAssetWriter)

**Files:**
- Create: `Sources/ClipKeeper/Recording/ScreenRecorder.swift`
- Modify: `Sources/ClipKeeper/Screenshot/ScreenCapturer.swift` (thêm helper `static func recordingTarget(for screen: NSScreen) async throws -> (SCDisplay, [SCRunningApplication])` và `static func shareableWindow(id: CGWindowID) async throws -> SCWindow?` — tái dùng `shareableContent`/`display(for:in:)`/`ownApplications`)

**Interfaces — Consumes:** `RecordingClock` (Task 1). **Produces:**
```swift
@available(macOS 15.0, *)
struct RecordingOptions {
    let screen: NSScreen
    let rect: CGRect            // điểm, gốc trên-trái, tương đối màn hình
    let fps: Int
    let systemAudio: Bool
    let microphone: Bool
    let visibleWindowIDs: [CGWindowID]   // cửa sổ của app mình vẫn được quay (khung camera)
}
@available(macOS 15.0, *)
@MainActor final class ScreenRecorder {
    init(options: RecordingOptions, outputURL: URL)
    var onUnexpectedStop: ((Error) -> Void)?   // luồng tự dừng; gọi trên main, sau khi đã chốt file
    private(set) var isPaused: Bool
    var elapsed: TimeInterval { get }          // trừ tạm dừng
    func start() async throws
    func pause(); func resume()
    /// Chốt file (.mov). Ném lỗi nếu chưa có khung hình nào.
    func stop() async throws -> URL
    func cancel() async                         // dừng + xoá file
}
```
Cách làm (người làm quyết chi tiết): `SCContentFilter(display:excludingApplications: [app mình] exceptingWindows: [SCWindow của visibleWindowIDs])`; `SCStreamConfiguration`: `sourceRect = rect`, `width/height = rect × pointPixelScale` (làm tròn **chẵn**), `minimumFrameInterval = 1/fps`, `showsCursor = true`, `capturesAudio = systemAudio`, `excludesCurrentProcessAudio = true`, `captureMicrophone = microphone`, `sampleRate 48000`, `channelCount 2`. Ba `SCStreamOutput` (`.screen`, `.audio`, `.microphone`) trên một serial queue; phần ghi (`AVAssetWriter` `.mov`, input H.264 `expectsMediaDataInRealTime`, một input AAC cho mỗi nguồn âm đang bật) sống trong một lớp không thuộc MainActor, chỉ chạm từ queue đó. Bỏ khung `.screen` có `SCStreamFrameInfo.status != .complete`. Phiên ghi bắt đầu ở PTS khung hình đầu; mọi mẫu (hình + tiếng) đi qua `RecordingClock.adjusted` rồi `CMSampleBufferCreateCopyWithNewTiming`; mẫu nil (đang dừng) bị bỏ. `SCStreamDelegate.stream(_:didStopWithError:)` → chốt file → `onUnexpectedStop` trên main.

- [ ] Step 1: Không có test tự động (cần quyền Ghi màn hình trên máy thật) — kiểm tra tay ở Task 7. Ở task này: `swift build` sạch (cả cảnh báo Sendable/concurrency), tự rà kỹ đường đi luồng giữa queue mẫu và MainActor.
- [ ] Step 2: Commit `feat: record screen, system audio and microphone with pause`.

### Task 6: Khung camera + đếm ngược + viền + HUD khi quay

**Files:**
- Create: `Sources/ClipKeeper/Recording/CameraBubbleWindow.swift`
- Create: `Sources/ClipKeeper/Recording/RecordingChrome.swift` (đếm ngược, viền vùng quay, HUD)

**Interfaces — Consumes:** `CameraBubblePlacement` (Task 2), `ScrollHUDPlacement` (có sẵn), `KeyablePanel` (có sẵn). **Produces:**
```swift
@MainActor final class CameraBubbleWindow {
    /// Mở camera mặc định, hiện khung tròn tại `CameraBubblePlacement.frame(in: region)` (Cocoa). Ném lỗi nếu không có camera.
    func show(in region: CGRect) throws
    var windowID: CGWindowID? { get }   // để ScreenRecorder quay cả cửa sổ này
    func close()
}
@MainActor final class RecordingChrome {
    init(screen: NSScreen, region: CGRect)              // region: Cocoa toàn cục
    /// Hiện 3-2-1 giữa vùng, xong gọi completion; Esc trong lúc đếm → onCancel.
    func countdown(onCancel: @escaping () -> Void) async -> Bool   // false = bị huỷ
    func showRecording(model: RecordingHUDModel)        // viền ngoài vùng + HUD (ScrollHUDPlacement)
    func close()
}
@MainActor @Observable final class RecordingHUDModel {
    var elapsed: TimeInterval; var isPaused: Bool
    var onPauseToggle: () -> Void; var onStop: () -> Void; var onCancel: () -> Void
}
```
Khung camera: `NSPanel` borderless, nền trong, `AVCaptureVideoPreviewLayer` (`videoGravity .resizeAspectFill`, `connection.automaticallyAdjustsVideoMirroring = false`, `isVideoMirrored = true`), layer bo tròn + viền trắng mảnh, `isMovableByWindowBackground = true`, level `.statusBar`, `animationBehavior = .none`. Đếm ngược / viền / HUD: panel `.screenSaver`, `ignoresMouseEvents` (trừ HUD), không vào video (app mình bị loại trừ). HUD: `● 00:42` (đỏ, nhấp nháy khi đang quay; vàng "Tạm dừng" khi dừng), nút ⏸/▶, ■ Dừng, ✕ Huỷ — SwiftUI, cùng phong cách `ScrollHUDView`.

- [ ] Step 1: `swift build` sạch. Step 2: Commit `feat: add camera bubble and recording countdown, border and HUD`.

### Task 7: Luồng chuẩn bị + điều phối quay (⌥⌘7)

**Files:**
- Create: `Sources/ClipKeeper/Recording/RecordingCoordinator.swift`
- Create: `Sources/ClipKeeper/Recording/RecordingSetupBar.swift`
- Modify: `Sources/ClipKeeper/Screenshot/CaptureOverlayController.swift`, `SelectionOverlayView.swift` (chế độ lớp phủ mới)
- Modify: `Sources/ClipKeeper/Screenshot/CaptureCoordinator.swift` (sở hữu `RecordingCoordinator`; `isBusy` gồm cả đang quay; `.recordScreen` khi đang quay = dừng)

**Interfaces — Consumes:** Task 4–6, `WindowPickerController` (có sẵn), `RecordingReviewController` (Task 8 — ở task này gọi qua closure `onRecorded: (URL) -> Void`, Task 8 nối vào).
**Produces:**
```swift
enum OverlayMode { case annotate, quick, ocr, scrolling, recordRegion, recordScreen }
// recordRegion: kéo chọn có tay nắm (như annotate, không thanh công cụ vẽ); ↩ → finish(.region); click không kéo giữ lớp phủ.
// recordScreen: click lên màn hình nào → finish(.region(frozen, nguyên khung màn hình)).
// CaptureOverlayController thêm: func confirmSelection()  — dùng cho nút "Quay" của thanh điều khiển.

@MainActor final class RecordingCoordinator {
    init(prefs: Preferences, onRecorded: @escaping (URL) -> Void)
    var isActive: Bool { get }          // từ lúc mở thanh chuẩn bị tới khi chốt file / huỷ
    func toggle()                       // ⌥⌘7: chưa hoạt động → begin; đang quay → stop
}
```
Thanh điều khiển (`RecordingSetupBar`, SwiftUI trong panel level trên lớp phủ, giữa cạnh trên màn hình có chuột): `[Vùng] [Cửa sổ] [Toàn màn hình] | [Tiếng máy] [Mic] [Camera] | [● Quay] [✕]`. Đổi chế độ thì đổi bộ chọn bên dưới: Vùng → `CaptureOverlayController(.recordRegion)`; Cửa sổ → `WindowPickerController` (`.window(w)` → vùng = `w.frame` đổi sang màn hình chứa phần lớn cửa sổ, kẹp trong màn đó; `.screen(p)` → nguyên màn hình); Toàn màn hình → `.recordScreen`. Bật Mic/Camera → `MediaPermissions.request`; từ chối → nút tự tắt + toast có nút "Mở cài đặt". Lưu lựa chọn vào `Preferences`. Esc/✕ huỷ.

Khi có vùng: đóng bộ chọn + thanh → camera (nếu bật; lỗi → toast, quay tiếp không camera) → `RecordingChrome.countdown` → `ScreenRecorder.start` (`visibleWindowIDs` = camera) → `showRecording`. Timer 0.5 s cập nhật `elapsed`. Dừng → `recorder.stop()` → đóng chrome + camera → `onRecorded(url)`. Huỷ → nếu `elapsed > 5` hỏi `NSAlert` "Huỷ bản quay?" → `recorder.cancel()`. `onUnexpectedStop` → như Dừng + toast "Quay bị dừng: <lý do>"; nếu chưa có khung → chỉ toast. Bản thô: `~/Library/Caches/ClipKeeper/Recordings/<UUID>.mov`.

- [ ] Step 1: `swift build` sạch; `swift test` xanh (đổi `OverlayMode` không làm vỡ test).
- [ ] Step 2: Kiểm tra tay (cài bằng `./build.sh --install --open`): quay vùng 5 s có tiếng máy (phát nhạc) → file .mov tạm phát được, có tiếng; tạm dừng 3 s giữa chừng → không có đoạn đứng; bật camera → khung tròn có trong video; HUD/viền không có trong video. Ghi kết quả vào báo cáo.
- [ ] Step 3: Commit `feat: add recording setup bar and coordinator`.

### Task 8: Cửa sổ xem lại & sửa — khung, phát, lưu, đóng

**Files:**
- Create: `Sources/ClipKeeper/Recording/RecordingReviewController.swift` (NSWindowController + vòng đời bản thô)
- Create: `Sources/ClipKeeper/Recording/RecordingReviewModel.swift` (`@Observable`, lịch sử hoàn tác)
- Create: `Sources/ClipKeeper/Recording/RecordingReviewView.swift` (SwiftUI: khung xem + thanh công cụ + thanh dưới)
- Modify: `RecordingCoordinator` / `CaptureCoordinator` nối `onRecorded` → mở cửa sổ; `AppModel.start()` (hoặc nơi khởi động tương đương) dọn bản thô > 24 giờ.

**Interfaces — Consumes:** `RecordingEdit`, `VideoExporter.makePreview/export`, `VideoFormat`, `ScreenshotFileNamer.uniqueURL(…, fileExtension:)`, `Preferences.recordingFolderURL/recordingFormat`. **Produces:**
```swift
@MainActor @Observable final class RecordingReviewModel {
    init(asset: AVURLAsset, edit: RecordingEdit)
    private(set) var edit: RecordingEdit
    var selectedSegment: Int?
    var isCropping: Bool
    var canUndo: Bool { get }; var canRedo: Bool { get }
    func apply(_ change: (inout RecordingEdit) -> Void)   // đẩy vào lịch sử, xoá nhánh redo
    func undo(); func redo()
    var onEditChanged: (() -> Void)?
}
@MainActor final class RecordingReviewController: NSWindowController, NSWindowDelegate {
    static func open(rawURL: URL, prefs: Preferences)   // giữ mạnh các cửa sổ đang mở trong một tập tĩnh
}
```
Khung xem: `AVPlayerView` (`controlsStyle = .none`), item = `AVPlayerItem(asset: preview.composition)` + `videoComposition` **không** áp crop khi xem (crop hiện bằng lớp tối — Task 9) — dựng lại item khi `onEditChanged` (debounce 0.2 s), giữ vị trí phát qua `sourceTime/outputTime`; `audioTimePitchAlgorithm = .spectral`. Thanh công cụ: Phát/Dừng (Space), Chia (S), Xoá đoạn (⌫), Tốc độ (menu), Crop / Bỏ crop, Hoàn tác ⌘Z / ⇧⌘Z. Thanh dưới: thời lượng sau sửa, Picker MP4/MOV/GIF (ghi `prefs.recordingFormat`), **Lưu** (⌘S; tắt khi `edit.isEmpty` hoặc đang xuất). Lưu → sheet tiến độ có nút Huỷ → `VideoExporter.export` vào `uniqueURL(in: recordingFolderURL, for: .now, fileExtension:)` (tạo thư mục nếu thiếu) → toast "Đã lưu video" + nút "Mở thư mục" (`NSWorkspace.activateFileViewerSelecting`) → đóng cửa sổ, xoá bản thô. Lỗi → `NSAlert` với thông điệp. Đóng khi chưa lưu → `NSAlert` "Bỏ video vừa quay?" (Bỏ / Huỷ) → Bỏ: xoá bản thô. Ở task này thanh thời gian là placeholder đơn giản (Slider vị trí phát) — Task 9 thay.

- [ ] Step 1: `swift build` sạch; `swift test` xanh. Step 2: Kiểm tra tay: quay → cửa sổ mở, phát được, Lưu MP4 → file trong `~/Movies/ClipKeeper`, đóng không lưu → hỏi. Step 3: Commit `feat: add recording review window with save and discard`.

### Task 9: Thanh thời gian + crop trên khung xem

**Files:**
- Create: `Sources/ClipKeeper/Recording/RecordingTimelineView.swift` (AppKit `NSView` hoặc SwiftUI `Canvas` + gesture)
- Create: `Sources/ClipKeeper/Recording/VideoCropOverlay.swift`
- Modify: `RecordingReviewView.swift` (thay placeholder)

**Interfaces — Consumes:** `RecordingReviewModel`, `RecordingEdit.segments/trimStart/trimEnd/setTrim/split/segmentIndex/setCrop`, `SelectionGeometry` (tay nắm, resize, move — có sẵn).

Thanh thời gian (trục = thời gian **bản thô**): dải ảnh thu nhỏ (`AVAssetImageGenerator`, ~1 ảnh/80 pt, sinh nền), đoạn bị xoá phủ gạch chéo đỏ nhạt, đoạn tăng tốc có nhãn "2×", đoạn đang chọn viền vàng, ranh giới đoạn là vạch trắng; hai tay nắm cắt (vàng) ở `trimStart/trimEnd`, phần ngoài tối đi; đầu phát (vạch trắng có núm) kéo được → seek (đổi sang thời gian output; nếu rơi vào đoạn xoá thì nhảy tới đầu đoạn giữ lại kế tiếp). Click vào đoạn → `selectedSegment`. Kéo tay nắm cắt → `model.apply { $0.setTrim(...) }` một lần khi thả (xem trước khi kéo).

Crop overlay: đặt trên vùng hình thật của `AVPlayerView` (`videoBounds`), chỉ hiện khi `isCropping` hoặc đã có crop: phần ngoài crop tối 50%, khung trắng + 8 tay nắm (`SelectionGeometry.handle/resize/move`), kéo trong khung để dời; thả chuột → `model.apply { $0.setCrop(rectPixel) }` (đổi toạ độ view → pixel video). Nhãn "W × H".

- [ ] Step 1: `swift build` sạch; `swift test` xanh. Step 2: Kiểm tra tay: chia 2 điểm, xoá đoạn giữa, đặt 2× một đoạn, cắt đầu/đuôi, crop → thời lượng hiển thị khớp, Lưu MP4 và GIF đúng nội dung. Step 3: Commit `feat: add recording timeline and crop editing`.

### Task 10: Tài liệu + kiểm thử tổng

**Files:** `README.md` (mục tính năng + phím ⌥⌘7 + checklist thủ công), không tạo file tài liệu mới.

- [ ] Step 1: Cập nhật README: dòng tính năng "Quay màn hình (⌥⌘7)…", bảng phím tắt, mục quyền Micro/Camera, checklist thủ công cho quay (tiếng máy, mic, cả hai → 1 track, tạm dừng, camera, cửa sổ, toàn màn hình, luồng tự dừng khi rút màn hình, GIF, đóng không lưu).
- [ ] Step 2: `swift build` + `swift test` + `./build.sh --install --open`; chạy checklist trên máy thật, ghi kết quả.
- [ ] Step 3: Commit `docs: document screen recording`.
