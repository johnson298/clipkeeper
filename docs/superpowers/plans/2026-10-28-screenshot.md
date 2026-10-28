# Chụp màn hình (Lightshot + OhMyShot) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Thêm chụp màn hình vào ClipKeeper: ⌥⌘1 toàn màn hình, ⌥⌘2 vùng + vẽ tại chỗ kiểu Lightshot, ⌥⌘3 cửa sổ, ⌥⌘4 OCR, ⌥⌘5 vùng nhanh, ⌥⌘6 chụp cuộn; ghim ảnh nổi, ghép ảnh (⌘M trong panel), watermark.

**Architecture:** Logic thuần (hình học vùng chọn, mô hình nét vẽ + undo, render CoreGraphics, ghép ảnh cuộn, bố cục ghép, watermark, OCR Vision, tên file) nằm trong `ClipKeeperCore/Screenshot/` và có test. Target app có `ClipKeeper/Screenshot/`: chụp đóng băng bằng ScreenCaptureKit, cửa sổ phủ AppKit mỗi màn hình (NSView flipped, toạ độ điểm gốc trên-trái), thanh công cụ SwiftUI, xuất ra pasteboard + ghi thẳng vào lịch sử.

**Tech Stack:** Swift 6 toolchain (package tools 5.10), AppKit, SwiftUI, ScreenCaptureKit (`SCScreenshotManager`, macOS 14), Vision (`VNRecognizeTextRequest`), CoreImage (`CIPixellate`), CoreText, Swift Testing, GRDB (sẵn có).

**Spec:** `docs/superpowers/specs/2026-10-28-screenshot-design.md`

## Global Constraints

- macOS 14+ (`.macOS(.v14)`), không thêm dependency SPM mới.
- Mọi chuỗi UI, comment, tên toast bằng tiếng Việt như phần còn lại của app.
- Phím mặc định: ⌥⌘1 toàn màn hình, ⌥⌘2 vùng + vẽ, ⌥⌘3 cửa sổ, ⌥⌘4 OCR, ⌥⌘5 vùng nhanh, ⌥⌘6 chụp cuộn.
- Ảnh xuất ở **độ phân giải pixel gốc** của màn hình chứa vùng chọn (Retina = ×2), định dạng PNG.
- Cửa sổ/HUD/toast của ClipKeeper không được lọt vào ảnh (lọc bằng `SCContentFilter(display:excludingApplications:[app của mình],exceptingWindows:[])`).
- Ảnh/chữ chụp được ghi pasteboard **kèm marker** `CapturePolicy.ownMarkerType` và **chèn thẳng vào `ClipStore`** (nguồn "ClipKeeper"); khi `prefs.isPaused` thì chỉ copy, không chèn.
- Không có quyền Screen Recording → toast "Cần quyền Ghi màn hình" + nút "Mở cài đặt", không hiện lớp phủ đen.
- Hệ toạ độ: mọi hình học trong Core là **điểm, gốc trên-trái, theo khung màn hình chứa vùng chọn**. Pixel = điểm × `scale`.
- Làm trên branch `feat/screenshot`, commit cục bộ cuối mỗi task (conventional commits, kết thúc bằng dòng `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`), **không push**. Mỗi task kết thúc bằng `swift build` + `swift test` xanh.

## Review Focus

1. **Hai màn hình khác scale / màn hình phụ toạ độ âm** — vùng chọn ở màn hình phụ (scale 1) phải xuất đúng kích thước pixel và đúng nội dung. → test `composeUsesSourceScaleForOutputSize` (Task 2) + mục checklist tay (Task 6).
2. **Click không kéo / vùng quá nhỏ** — không được xuất ảnh 0×0 hay crash; coi như chưa chọn. → test `tinySelectionIsNotUsable` (Task 1).
3. **Focus bàn phím & trả focus** — lớp phủ phải nhận Esc/⌘C/↩ mà không làm app đang dùng mất "frontmost"; đóng xong ⌘V dán được ngay vào chat. → dùng `KeyablePanel` non-activating như panel lịch sử; mục checklist tay (Task 6, 7).
4. **Bấm phím chụp khi lớp phủ/scroll session đang mở** — không mở chồng lớp phủ thứ hai; phím chụp mới bị bỏ qua cho tới khi phiên cũ đóng. → `CaptureCoordinator.isBusy` (Task 5) + checklist.
5. **Cuộn ngược / khung không đổi / header dính** khi chụp cuộn — không được nhân đôi nội dung. → tests `unchangedFrameIsIgnored`, `stickyHeaderIsNotRepeated`, `scrollUpReportsNoMatch` (Task 4).

---

### Task 1: Hình học vùng chọn + mô hình nét vẽ (Core)

**Files:**
- Create: `Sources/ClipKeeperCore/Screenshot/SelectionGeometry.swift`
- Create: `Sources/ClipKeeperCore/Screenshot/Annotation.swift`
- Test: `Tests/ClipKeeperCoreTests/SelectionGeometryTests.swift`, `Tests/ClipKeeperCoreTests/AnnotationDocumentTests.swift`

**Interfaces — Produces:**
```swift
public enum SelectionHandle: CaseIterable, Sendable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }
public enum SelectionGeometry {
    public static let minSize: CGFloat = 4
    public static func rect(from a: CGPoint, to b: CGPoint, within bounds: CGRect) -> CGRect      // chuẩn hoá + kẹp trong bounds
    public static func isUsable(_ rect: CGRect) -> Bool                                           // w,h >= minSize
    public static func handle(at p: CGPoint, of rect: CGRect, tolerance: CGFloat = 6) -> SelectionHandle?
    public static func resize(_ rect: CGRect, handle: SelectionHandle, to p: CGPoint, within bounds: CGRect) -> CGRect // kéo qua cạnh đối diện → lật, vẫn chuẩn hoá
    public static func move(_ rect: CGRect, by delta: CGVector, within bounds: CGRect) -> CGRect  // giữ nguyên kích thước, đẩy vào trong bounds
    public static func toolbarOrigin(for selection: CGRect, toolbarSize: CGSize, within bounds: CGRect, gap: CGFloat = 8) -> CGPoint
}
public enum AnnotationTool: String, CaseIterable, Codable, Sendable { case arrow, line, rectangle, ellipse, pen, highlighter, text, blur, counter }
public struct RGBAColor: Codable, Hashable, Sendable {
    public var red, green, blue, alpha: Double
    public static let palette: [RGBAColor]  // 8 màu: đỏ (mặc định, index 0), cam, vàng, xanh lá, xanh dương, tím, đen, trắng
    public var cgColor: CGColor { get }
}
public enum StrokeWidth: Int, CaseIterable, Codable, Sendable { case thin = 2, medium = 4, thick = 8 }  // điểm
public struct Annotation: Equatable, Sendable {
    public var tool: AnnotationTool; public var color: RGBAColor; public var width: StrokeWidth
    public var points: [CGPoint]   // arrow/line/rectangle/ellipse/blur: [start, end]; pen/highlighter: đường; text: [gốc trên-trái]; counter: [tâm]
    public var text: String        // chỉ cho .text
    public var number: Int         // chỉ cho .counter
    public var bounds: CGRect { get }  // khung bao (dùng cho blur và kiểm tra rỗng)
}
public struct AnnotationDocument: Equatable, Sendable {
    public init()
    public private(set) var annotations: [Annotation]
    public var canUndo: Bool { get }; public var canRedo: Bool { get }
    public var nextCounterNumber: Int { get }   // lớn nhất hiện có + 1, bắt đầu 1
    public mutating func add(_ a: Annotation)   // xoá nhánh redo
    public mutating func undo(); public mutating func redo()
}
```
`toolbarOrigin`: ưu tiên dưới vùng chọn, căn phải với cạnh phải vùng; không đủ chỗ dưới → trên; không đủ cả hai → bên trong sát đáy vùng chọn; luôn kẹp trong `bounds`.

- [ ] **Step 1: Viết test (RED)** — `SelectionGeometryTests`:
  - `rectNormalizesReverseDrag`: `rect(from:(50,60), to:(10,20), within:(0,0,100,100)) == (10,20,40,40)`
  - `rectClampsToBounds`: from (-10,-10) to (120,50) trong (0,0,100,100) → (0,0,100,50)
  - `tinySelectionIsNotUsable`: `isUsable((5,5,3,10)) == false`, `isUsable((5,5,4,4)) == true`, `isUsable(.zero) == false`
  - `handleHitTest`: rect (10,10,100,50): (10,10) → `.topLeft`; (60,60) → `.bottom`; (60,35) → nil
  - `resizeBottomRightGrows`: `.bottomRight` tới (150,90) → (10,10,140,80)
  - `resizePastOppositeEdgeFlips`: `.left` tới (130,y) → (110,10,20,50)
  - `moveStaysInsideBounds`: (10,10,40,40) by (+100,0) trong (0,0,100,100) → (60,10,40,40)
  - `toolbarGoesBelowThenAboveThenInside`: bounds (0,0,1000,800), toolbar (300,36); selection (100,100,400,200) → y = 308, x = 200; selection (100,700,400,90) → y = 700-8-36 = 656; selection (0,0,1000,800) → y = 800-8-36 = 756 (bên trong)
- `AnnotationDocumentTests`:
  - `undoRedoRoundTrip`: add a, add b → undo → `[a]`, canRedo → redo → `[a,b]`
  - `addAfterUndoClearsRedo`: add a, b, undo, add c → `[a,c]`, `canRedo == false`
  - `counterNumbersContinueFromMax`: add counter number 1, 2 → `nextCounterNumber == 3`; undo → 2; doc rỗng → 1
  - `paletteStartsWithRed`: `RGBAColor.palette.count == 8`, `palette[0] == RGBAColor(red:1, green:0.23, blue:0.19, alpha:1)` (đỏ hệ thống)

- [ ] **Step 2:** `swift test --filter "SelectionGeometry|AnnotationDocument"` → FAIL (không biên dịch được).
- [ ] **Step 3:** Cài đặt hai file theo Interfaces.
- [ ] **Step 4:** `swift test` → tất cả PASS.

---

### Task 2: Render nét vẽ, ghép ảnh xuất, watermark, tên file (Core)

**Files:**
- Create: `Sources/ClipKeeperCore/Screenshot/AnnotationRenderer.swift`
- Create: `Sources/ClipKeeperCore/Screenshot/ScreenshotComposer.swift` (gồm `WatermarkSettings`, `WatermarkPosition`)
- Create: `Sources/ClipKeeperCore/Screenshot/ScreenshotFileNamer.swift`
- Modify: `Sources/ClipKeeperCore/Capture/CapturePolicy.swift` — thêm `imageClip`
- Test: `Tests/ClipKeeperCoreTests/ScreenshotComposerTests.swift`

**Interfaces — Consumes:** Task 1 (`Annotation`, `RGBAColor`, `StrokeWidth`).
**Produces:**
```swift
public enum AnnotationRenderer {
    /// ctx đã ở hệ điểm gốc trên-trái của màn hình (người gọi tự translate/scale). `source` = ảnh đóng băng (pixel, `sourceScale`) để làm blur.
    public static func draw(_ annotations: [Annotation], in ctx: CGContext, source: CGImage?, sourceScale: CGFloat)
    public static func arrowHead(from: CGPoint, to: CGPoint, width: CGFloat) -> [CGPoint]   // 3 điểm: mũi + 2 cánh
    public static func fontSize(for width: StrokeWidth) -> CGFloat     // thin 16, medium 22, thick 32
    public static func counterRadius(for width: StrokeWidth) -> CGFloat // thin 11, medium 14, thick 18
}
public enum WatermarkPosition: String, CaseIterable, Codable, Sendable { case topLeft, topRight, bottomLeft, bottomRight, center }
public struct WatermarkSettings: Codable, Equatable, Sendable {
    public var isEnabled = false; public var text = ""; public var imagePath: String?
    public var position: WatermarkPosition = .bottomRight; public var opacity: Double = 0.5
    public init()
}
public enum ScreenshotComposer {
    /// Crop `selection` (điểm) từ `source` + vẽ nét + watermark (nếu bật). Kết quả kích thước = round(selection.size × sourceScale).
    public static func compose(source: CGImage, sourceScale: CGFloat, selection: CGRect, annotations: [Annotation],
                               watermark: WatermarkSettings?, watermarkImage: CGImage?) -> CGImage?
    public static func applyWatermark(to image: CGImage, settings: WatermarkSettings, logo: CGImage?) -> CGImage
    public static func watermarkFrame(contentSize: CGSize, canvas: CGSize, position: WatermarkPosition, margin: CGFloat) -> CGRect // gốc trên-trái
    public static func pngData(_ image: CGImage) -> Data?
}
public enum ScreenshotFileNamer {
    public static func fileName(for date: Date, timeZone: TimeZone = .current) -> String   // "ClipKeeper 2026-10-28 at 14.03.22.png"
    public static func uniqueURL(in folder: URL, for date: Date, fileManager: FileManager = .default) -> URL // trùng → " (2)", " (3)"…
}
extension CapturePolicy {
    /// Clip ảnh do chính app tạo (cùng cách băm với ảnh copy thường để chống trùng).
    public static func imageClip(png: Data, size: CGSize, sourceAppName: String = "ClipKeeper") -> CapturedClip
}
```
Chi tiết vẽ (builder chốt trong giới hạn này): highlight = nét `width × 4`, alpha 0.4, đầu tròn; blur = crop `source` theo `bounds × sourceScale`, `CIPixellate` scale `max(8, 12 × sourceScale)`, vẽ lại vào `bounds`; text = CoreText, màu `color`, `fontSize(for:)`, nhiều dòng; counter = hình tròn đặc màu `color`, số trắng đậm; rectangle/ellipse = chỉ viền. Watermark: chữ trắng có bóng đen nhẹ, cỡ = `max(12, canvas.height × 0.04)`; logo cao `canvas.height × 0.1`; margin 16 px; `opacity` áp cho cả hai.

- [ ] **Step 1: Viết test (RED)** — `ScreenshotComposerTests` (tạo ảnh nguồn bằng CGContext: 200×100 pixel, nửa trái đỏ, nửa phải xanh):
  - `composeCropsSelectionAtPixelScale`: scale 2, selection (0,0,50,25) → ảnh 100×50, pixel giữa là đỏ
  - `composeUsesSourceScaleForOutputSize`: cùng nguồn coi là scale 1, selection (100,0,100,100) → 100×100, pixel giữa xanh
  - `composeDrawsRectangleAnnotation`: scale 1, selection (0,0,200,100), annotation `.rectangle` màu trắng thick từ (20,20) tới (80,80) → pixel (20,50) trắng, pixel (50,50) vẫn đỏ
  - `annotationsOutsideSelectionAreOffsetCorrectly`: selection (100,0,100,100), rectangle trắng (110,10)-(150,50) → pixel (10,30) của ảnh xuất là trắng
  - `blurChangesPixels`: nguồn sọc 1px đen/trắng; blur cả vùng → hai pixel cạnh nhau bằng nhau
  - `arrowHeadPointsAtTip`: `arrowHead(from:(0,0), to:(100,0), width:4)[0] == (100,0)`; hai cánh có x < 100, đối xứng qua y=0
  - `watermarkFrameCorners`: content (100,20), canvas (1000,500), margin 16: bottomRight → (884,464,100,20); topLeft → (16,16,...); center → (450,240,...)
  - `watermarkDisabledLeavesImageUntouched`: `isEnabled=false` → ảnh xuất giống hệt không watermark (so `pngData`)
  - `fileNameFormat`: date 2026-10-28 14:03:22 UTC, timeZone UTC → `"ClipKeeper 2026-10-28 at 14.03.22.png"`
  - `uniqueURLAppendsCounter`: tạo sẵn file trùng tên trong thư mục tạm → kết quả kết thúc bằng `" (2).png"`
  - `imageClipHashMatchesCopiedImage`: `CapturePolicy.imageClip(png: d, size:)` có `contentHash` bằng `evaluate` của snapshot chứa cùng PNG
- [ ] **Step 2:** `swift test --filter ScreenshotComposer` → FAIL.
- [ ] **Step 3:** Cài đặt.
- [ ] **Step 4:** `swift test` → PASS.

---

### Task 3: OCR + ghép ảnh + ⌘M cho ảnh trong panel (Core)

**Files:**
- Create: `Sources/ClipKeeperCore/Screenshot/TextRecognizer.swift`
- Create: `Sources/ClipKeeperCore/Screenshot/ImageCombiner.swift`
- Modify: `Sources/ClipKeeperCore/Panel/PanelViewModel.swift` (merge cho ảnh)
- Modify: `Sources/ClipKeeper/UI/MergeMenu.swift` (hiện lựa chọn bố cục khi gộp ảnh)
- Test: `Tests/ClipKeeperCoreTests/TextRecognizerTests.swift`, `Tests/ClipKeeperCoreTests/ImageCombinerTests.swift`, thêm vào `PanelViewModelTests.swift`

**Interfaces — Produces:**
```swift
public enum TextRecognizer {
    /// Vision .accurate, ngôn ngữ = ["vi-VT", "en-US"] ∩ supportedRecognitionLanguages; dòng sắp trên→dưới, nối "\n".
    public static func recognize(_ image: CGImage) async throws -> String
}
public enum CombineLayout: String, CaseIterable, Identifiable, Sendable {
    case horizontal, vertical, grid
    public var id: String { rawValue }
    public var title: String { get }   // "Ngang", "Dọc", "Lưới"
}
public enum ImageCombiner {
    public static let gap: CGFloat = 12
    /// horizontal: co về chiều cao nhỏ nhất; vertical: co về chiều rộng nhỏ nhất; grid: cols = ceil(sqrt(n)), mỗi ô rộng = chiều rộng nhỏ nhất, hàng cao = ô cao nhất trong hàng, căn trên. Khe `gap` giữa ảnh, không viền ngoài.
    public static func frames(for sizes: [CGSize], layout: CombineLayout, gap: CGFloat = gap) -> (canvas: CGSize, frames: [CGRect])
    public static func combine(_ images: [CGImage], layout: CombineLayout) -> CGImage?   // nền trắng
}
// PanelViewModel
public var isImageMerge: Bool { get }          // mọi markedItems là .image và >= 2
@ObservationIgnored public var onCombineImages: ([ClipItem], CombineLayout) -> Void
public func apply(_ layout: CombineLayout)     // đóng overlay, xoá mark, gọi onCombineImages
// moveMerge / applySelectedMerge dùng CombineLayout.allCases khi isImageMerge
```
`openMerge()`: cho qua khi `isImageMerge` **hoặc** ≥2 mục văn bản như cũ; lựa chọn lẫn lộn ảnh + chữ vẫn gộp phần chữ như hiện tại (quyết định của builder, giữ hành vi cũ).

- [ ] **Step 1: Viết test (RED)**
  - `TextRecognizerTests.recognizesRenderedVietnameseText`: render "Xin chào ClipKeeper" (CoreText, 48pt, đen trên trắng, 900×120) → kết quả chứa "ClipKeeper" và chứa "chào" (so khớp sau `VietnameseFolding.fold` nếu cần: chứa "chao")
  - `TextRecognizerTests.blankImageReturnsEmpty`: ảnh trắng → `""`
  - `ImageCombinerTests.horizontalScalesToSmallestHeight`: sizes (100,50),(200,200) → frames [(0,0,100,50),(112,0,50,50)], canvas (162,50)
  - `verticalScalesToSmallestWidth`: (100,50),(200,200) → [(0,0,100,50),(0,62,100,100)], canvas (100,162)
  - `gridUsesSquareColumns`: 3 ảnh 100×100 → cols 2; frames [(0,0),(112,0),(0,112)], canvas (212,212)
  - `combineFillsGapWithWhite`: 2 ảnh đỏ 10×10 ngang → pixel x=15 trắng
  - `PanelViewModelTests.imageMergeOffersLayouts`: chèn 2 ảnh, mark cả hai → `openMerge()` → overlay `.merge`, `isImageMerge`; `apply(.vertical)` gọi `onCombineImages` với 2 mục và `.vertical`, overlay `.none`
- [ ] **Step 2:** `swift test --filter "TextRecognizer|ImageCombiner|PanelViewModel"` → FAIL.
- [ ] **Step 3:** Cài đặt; `MergeMenu` hiển thị `CombineLayout` (tiêu đề "Ghép \(n) ảnh", mô tả "Cạnh nhau" / "Chồng lên nhau" / "Dạng lưới") khi `model.isImageMerge`.
- [ ] **Step 4:** `swift test` + `swift build` → PASS.

---

### Task 4: Ghép ảnh chụp cuộn (Core)

**Files:**
- Create: `Sources/ClipKeeperCore/Screenshot/ScrollStitcher.swift`
- Test: `Tests/ClipKeeperCoreTests/ScrollStitcherTests.swift`

**Interfaces — Produces:**
```swift
public struct ScrollStitcher {
    public enum AddResult: Equatable, Sendable { case first, appended(rows: Int), unchanged, noMatch, reachedLimit }
    public init(maxHeight: Int = 20_000, minOverlap: Int = 24)
    public private(set) var height: Int          // chiều cao (pixel) ảnh ghép hiện tại
    public mutating func add(_ frame: CGImage) -> AddResult
    public func makeImage() -> CGImage?
    static func rowHashes(_ image: CGImage) -> [UInt64]                          // internal, để test
    static func scrollOffset(previous: [UInt64], next: [UInt64], minOverlap: Int) -> Int?  // internal
}
```
Thuật toán (mọi khung cùng kích thước, so với khung **trước**):
```
header = số hàng đầu giống nhau giữa prev và next; footer = số hàng cuối giống nhau (không chồng header)
nếu header + footer >= h → .unchanged
band = [header, h - footer); với dy = 1 … (bandLen - minOverlap):
    nếu next[header ..< h-footer-dy] == prev[header+dy ..< h-footer] → offset = dy (lấy dy nhỏ nhất khớp)
không có dy → .noMatch (khung bị bỏ, prev giữ nguyên)
có dy → nối các hàng next[h-footer-dy ..< h-footer] (dải mới) vào sau phần thân; footer lấy từ khung cuối khi makeImage
vượt maxHeight → cắt bớt dải tới vừa đủ rồi trả .reachedLimit (các lần add sau cũng .reachedLimit)
```
Băm hàng: FNV-1a 64-bit trên byte RGBA của hàng (vẽ khung vào bitmap RGBA8 premultipliedLast để chuẩn hoá).

- [ ] **Step 1: Viết test (RED)** — dựng "trang dài" 100 px rộng × 600 px cao, mỗi hàng một màu khác nhau theo chỉ số (không lặp); khung = cửa sổ 100×200 tại offset y.
  - `firstFrameIsBase`: add(frame y=0) → `.first`, height 200
  - `appendsScrolledRows`: y=0 rồi y=50 → `.appended(rows: 50)`, height 250; `makeImage()` hàng 249 = hàng 249 của trang
  - `unchangedFrameIsIgnored`: y=0, y=0 → `.unchanged`, height 200
  - `stickyHeaderIsNotRepeated`: khung = 30 hàng header cố định (màu riêng) + nội dung trang cuộn bên dưới; y=0, 40, 80 → height = 200 + 80; ảnh có đúng một header ở trên cùng
  - `scrollUpReportsNoMatch`: y=100 rồi y=50 → `.noMatch`, height không đổi
  - `jumpTooFarReportsNoMatch`: y=0 rồi y=190 (chồng < minOverlap) → `.noMatch`
  - `stopsAtMaxHeight`: `maxHeight: 260`, y=0, 50, 100 → lần 3 `.reachedLimit`, height 260
- [ ] **Step 2:** `swift test --filter ScrollStitcher` → FAIL.
- [ ] **Step 3:** Cài đặt.
- [ ] **Step 4:** `swift test` → PASS.

---

### Task 5: Nền tảng app: phím tắt, quyền, chụp ScreenCaptureKit, xuất ảnh, ⌥⌘1, ghép ảnh trong panel

**Files:**
- Modify: `Sources/ClipKeeperCore/Hotkey/HotkeyCombo.swift` — thêm 6 case **ở cuối** `HotkeyAction` (thứ tự = id Carbon)
- Modify: `Sources/ClipKeeper/App/Preferences.swift` — `screenshotFolder: String`, `watermark: WatermarkSettings` (JSON), `annotationTool: AnnotationTool`, `annotationColorIndex: Int`, `annotationWidth: StrokeWidth`
- Create: `Sources/ClipKeeper/Screenshot/ScreenCapturer.swift`
- Create: `Sources/ClipKeeper/Screenshot/ScreenshotOutput.swift`
- Create: `Sources/ClipKeeper/Screenshot/CaptureCoordinator.swift`
- Create: `Sources/ClipKeeper/App/AppModel+Screenshot.swift`
- Modify: `Sources/ClipKeeper/App/AppModel.swift` (`perform` gọi các case mới; nối `panelModel.onCombineImages`)
- Modify: `Sources/ClipKeeper/App/ClipKeeperApp.swift` (menu: "Chụp màn hình" — các mục kèm phím)
- Modify: `Sources/ClipKeeper/UI/SettingsView.swift` (tab Quyền: mục "Ghi màn hình")
- Test: thêm vào `Tests/ClipKeeperCoreTests/HotkeyComboTests.swift`

**Interfaces — Consumes:** Task 2 (`ScreenshotComposer`, `ScreenshotFileNamer`, `CapturePolicy.imageClip`, `WatermarkSettings`), Task 3 (`ImageCombiner`, `onCombineImages`).
**Produces:**
```swift
// Core
public enum HotkeyAction { …, captureScreen, captureRegion, captureWindow, captureText, quickCapture, scrollingCapture }
// titles: "Chụp toàn màn hình", "Chụp vùng & vẽ", "Chụp cửa sổ", "Chụp chữ (OCR)", "Chụp vùng nhanh", "Chụp cuộn trang"
// default: ⌥⌘1 … ⌥⌘6 (keyCode 18,19,20,21,23,22)

// App
struct FrozenScreen { let screen: NSScreen; let image: CGImage; let scale: CGFloat }   // image = cả màn hình, pixel
@MainActor enum ScreenCapturer {
    static var hasPermission: Bool                 // CGPreflightScreenCaptureAccess()
    static func requestPermission()                // CGRequestScreenCaptureAccess()
    static func openPermissionSettings()           // x-apple.systempreferences:…?Privacy_ScreenCapture
    static func captureScreens() async throws -> [FrozenScreen]          // mọi màn hình, loại trừ app mình
    static func captureScreen(containing point: NSPoint) async throws -> FrozenScreen
    static func shareableWindows() async throws -> [SCWindow]            // onScreen, layer 0, không phải app mình, w,h > 40
    static func captureWindow(_ window: SCWindow) async throws -> CGImage // desktopIndependentWindow, ignoreShadowsSingleWindow = true, pixel gốc
    static func captureRect(_ rect: CGRect, on screen: NSScreen) async throws -> CGImage // rect: điểm, gốc trên-trái theo màn hình (dùng cho chụp cuộn)
}
@MainActor final class ScreenshotOutput {
    init(store: ClipStore, prefs: Preferences, onHistoryChanged: @escaping () -> Void)
    func finalize(_ image: CGImage) -> CGImage            // áp watermark nếu bật
    func copy(_ image: CGImage)                            // pasteboard PNG+TIFF + marker; chèn store nếu !isPaused; âm "Grab" nếu playSound
    func copy(text: String)                                // OCR
    func save(_ image: CGImage) -> URL?                    // vào screenshotFolder (tạo nếu thiếu); toast có nút "Mở thư mục"
    func print(_ image: CGImage)                           // NSPrintOperation với NSImageView, fit trang
    func combine(_ items: [ClipItem], layout: CombineLayout) -> ClipItem?   // đọc PNG từ store.imageURL, ImageCombiner, chèn store
}
@MainActor final class CaptureCoordinator {
    init(output: ScreenshotOutput)
    var isBusy: Bool { get }                               // đang có lớp phủ / phiên cuộn
    func run(_ action: HotkeyAction)                       // bỏ qua nếu isBusy hoặc !hasPermission (→ toast + requestPermission)
}
```
Trong task này `run` chỉ làm `.captureScreen` (⌥⌘1: màn hình chứa `NSEvent.mouseLocation` → `finalize` → `copy` → toast "Đã copy ảnh màn hình"); các case khác gọi stub `ToastCenter.shared.show("Sắp có")` và sẽ được thay ở Task 6–9. `onCombineImages` → `output.combine` → `paste(item, .original)` như gộp text.

- [ ] **Step 1: Test (RED)** — `HotkeyComboTests.screenshotDefaultsAreOptionCommandDigits`: `HotkeyAction.captureScreen.defaultCombo == HotkeyCombo(keyCode: 18, modifiers: [.option, .command], key: "1")` … tới `.scrollingCapture` (22, "6"); `allDefaultCombosAreUnique`: `Set(HotkeyAction.allCases.map(\.defaultCombo)).count == HotkeyAction.allCases.count`.
- [ ] **Step 2:** `swift test --filter HotkeyCombo` → FAIL.
- [ ] **Step 3:** Cài đặt theo Interfaces. Tra cứu API ScreenCaptureKit bằng `npx ctx7@latest docs /websites/developer_apple_screencapturekit "<câu hỏi>"` khi cần (SCShareableContent.current, SCContentFilter, SCStreamConfiguration width/height/sourceRect/showsCursor=false, SCScreenshotManager.captureImage). Map `NSScreen` ↔ `SCDisplay` qua `NSScreen.deviceDescription["NSScreenNumber"]` = `SCDisplay.displayID`.
- [ ] **Step 4:** `swift test` + `swift build` → PASS.
- [ ] **Step 5 (tay):** `./build.sh --open` (thoát bản đang chạy trước), bấm ⌥⌘1 → lần đầu xin quyền; cấp quyền → ⌥⌘1 lại → toast, ⌘V vào TextEdit ra ảnh đúng độ nét; mục mới ở đầu lịch sử.

---

### Task 6: Lớp phủ chọn vùng + ⌥⌘5 chụp nhanh + ⌥⌘4 OCR

**Files:**
- Create: `Sources/ClipKeeper/Screenshot/CaptureOverlayController.swift`
- Create: `Sources/ClipKeeper/Screenshot/SelectionOverlayView.swift`
- Modify: `Sources/ClipKeeper/Screenshot/CaptureCoordinator.swift`

**Interfaces — Consumes:** Task 1 (`SelectionGeometry`), Task 2, Task 3 (`TextRecognizer`), Task 5.
**Produces:**
```swift
enum OverlayMode { case annotate, quick, ocr, scrolling }
@MainActor final class CaptureOverlayController {
    init(screens: [FrozenScreen], mode: OverlayMode)
    var onFinish: (OverlayResult) -> Void
    func show()      // mỗi màn hình một KeyablePanel (level .screenSaver, borderless, non-activating, phủ screen.frame); panel dưới chuột làm key
    func close()
}
enum OverlayResult { case cancelled; case region(FrozenScreen, CGRect /*điểm, trên-trái*/, [Annotation]); case action(OverlayAction, FrozenScreen, CGRect, [Annotation]) }
enum OverlayAction { case copy, save, print, pin }
final class SelectionOverlayView: NSView {      // isFlipped = true
    var selection: CGRect?                       // chỉ màn hình đang kéo có selection; màn hình khác chỉ tối
    // vẽ: ảnh đóng băng, phủ đen alpha 0.45 ngoài vùng chọn, viền 1pt trắng + 8 tay nắm (chỉ ở mode annotate), nhãn "W × H" (pixel) ở góc trên-trái phía ngoài vùng
    // con trỏ chữ thập; tay nắm đổi con trỏ resize
}
```
Hành vi: kéo chuột → `SelectionGeometry.rect`; thả chuột: `quick`/`ocr` → nếu `isUsable` thì `onFinish(.region…)` ngay, không thì bỏ vùng (vẫn mở); `annotate` → giữ vùng (Task 7 thêm thanh công cụ); Esc → `.cancelled`. Coordinator: `.quickCapture` → `captureScreens` → overlay `.quick` → `ScreenshotComposer.compose` (không nét vẽ) → `finalize` → `copy` → toast "Đã copy ảnh". `.captureText` → overlay `.ocr` → crop → `TextRecognizer.recognize` → rỗng: toast "Không tìm thấy chữ"; có: `copy(text:)` + toast "Đã copy \(n) ký tự".

- [ ] **Step 1:** Cài đặt; `swift build` sạch, `swift test` xanh.
- [ ] **Step 2 (tay, ghi vào README checklist):** ⌥⌘5 kéo vùng → ⌘V vào TextEdit đúng vùng, đúng độ nét; click không kéo → không có gì xảy ra, Esc thoát; ⌥⌘5 trên màn hình phụ (nếu có) đúng vùng; ⌥⌘4 vùng có chữ tiếng Việt → ⌘V ra chữ có dấu; bấm ⌥⌘5 lần nữa khi lớp phủ đang mở → không mở chồng; đóng lớp phủ xong ⌘V dán được ngay vào app trước đó (focus không bị cướp).

---

### Task 7: ⌥⌘2 — vẽ tại chỗ + thanh công cụ + copy/lưu/in/ghim

**Files:**
- Create: `Sources/ClipKeeper/Screenshot/AnnotationToolbar.swift` (SwiftUI view + `@Observable final class AnnotationToolbarModel`)
- Create: `Sources/ClipKeeper/Screenshot/AnnotationInteraction.swift` (xử lý chuột/phím vẽ, ô nhập chữ)
- Create: `Sources/ClipKeeper/Screenshot/PinnedImageWindow.swift`
- Modify: `SelectionOverlayView.swift`, `CaptureOverlayController.swift`, `CaptureCoordinator.swift`

**Interfaces — Consumes:** Task 1 (`AnnotationDocument`, `AnnotationTool`, `RGBAColor.palette`, `StrokeWidth`, `toolbarOrigin`), Task 2 (`AnnotationRenderer.draw`), Task 5 (`Preferences.annotationTool/ColorIndex/Width`, `ScreenshotOutput`), Task 6.
**Produces:**
```swift
@MainActor @Observable final class AnnotationToolbarModel {
    var tool: AnnotationTool; var colorIndex: Int; var width: StrokeWidth
    var document: AnnotationDocument
    var onAction: (OverlayAction) -> Void; var onCancel: () -> Void
}
@MainActor final class PinnedImageWindow: NSPanel {
    static func show(_ image: CGImage, scale: CGFloat, at frame: CGRect)   // giữ tham chiếu tĩnh tới các cửa sổ đang mở
}
```
Hành vi:
- Thả chuột lần đầu → thanh công cụ (NSHostingView trong cùng panel, vị trí `toolbarOrigin`, cập nhật khi vùng đổi). Nút theo thứ tự: mũi tên, đường, khung, elip, bút, highlight, chữ, làm mờ, đánh số · 8 chấm màu · 3 độ dày · undo, redo · copy, lưu, in, ghim, đóng. Mỗi nút có `.help` kèm phím.
- Công cụ/màu/độ dày khởi tạo từ `Preferences` (lần đầu: `.arrow`, đỏ, `.medium`) và ghi lại khi đổi.
- Kéo trong vùng chọn = vẽ bằng công cụ hiện tại; kéo tay nắm = đổi kích thước; **giữ Space + kéo** = di chuyển vùng. Nét vẽ lưu theo toạ độ màn hình (đổi vùng không làm nét dịch). Nét có `bounds` < 2pt (click) bị bỏ, trừ `.text` và `.counter`.
- `.text`: click → `NSTextView` không viền trong lớp phủ tại điểm click, màu/cỡ theo công cụ; ↩ xuống dòng; click ra ngoài hoặc đổi công cụ → chốt (rỗng thì bỏ). Khi ô chữ đang mở, ⌘C/↩ không kích hoạt copy.
- `.counter`: click → số `document.nextCounterNumber`.
- Phím: ⌘C hoặc ↩ → copy & đóng; ⌘S lưu (đóng); ⌘P in (đóng); ⌘Z / ⇧⌘Z; Esc → đang gõ chữ thì chốt chữ, không thì huỷ; phím số 1…9 không dùng.
- Coordinator: `.action(a, screen, rect, annotations)` → `ScreenshotComposer.compose(..., watermark: nil)` → `output.finalize` → copy/save/print; `.pin` → `PinnedImageWindow.show(image, scale:, at: vị trí vùng chọn trên màn hình)` (ảnh ghim **không** watermark, không vào lịch sử).
- Ghim: borderless, `.floating`, có bóng; kéo để di chuyển; cuộn chuột phóng 25%–400% quanh con trỏ; double-click hoặc Esc (khi focus) đóng; chuột phải: "Copy", "Lưu", "Đóng".

- [ ] **Step 1:** Cài đặt; `swift build` sạch, `swift test` xanh.
- [ ] **Step 2 (tay):** ⌥⌘2 → kéo vùng → kéo mũi tên ngay (không cần chọn công cụ) → ↩ → ⌘V vào chat: có mũi tên, đúng độ nét. Thử đủ 9 công cụ, đổi màu/độ dày, undo/redo, chữ tiếng Việt có dấu (bộ gõ Telex), đánh số 1-2-3, làm mờ; ⌘S → file trong `~/Pictures/ClipKeeper`; ⌘P → hộp thoại in; ghim → cửa sổ nổi kéo/phóng/đóng được; mở lại ⌥⌘2 → nhớ công cụ/màu lần trước.

---

### Task 8: ⌥⌘3 — chụp cửa sổ

**Files:**
- Create: `Sources/ClipKeeper/Screenshot/WindowPickerController.swift`
- Modify: `CaptureCoordinator.swift`

**Interfaces — Consumes:** Task 5 (`ScreenCapturer.shareableWindows`, `captureWindow`, `captureScreen`).
Hành vi: lấy danh sách `SCWindow` (thứ tự trên→dưới), mỗi màn hình một panel trong suốt `ignoresMouseEvents = false`, rê chuột → cửa sổ trên cùng chứa con trỏ được phủ xanh (`Theme.accent` alpha 0.25 + viền 2pt) kèm nhãn tên app; click → `captureWindow` → `finalize` → `copy` → toast "Đã copy cửa sổ \(tên app)"; click vào chỗ không có cửa sổ → chụp cả màn hình đó; Esc huỷ. Đổi toạ độ `SCWindow.frame` (gốc trên-trái toàn cục CG) sang toạ độ panel.

- [ ] **Step 1:** Cài đặt; `swift build`, `swift test` xanh.
- [ ] **Step 2 (tay):** ⌥⌘3 rê qua các cửa sổ → khung xanh đúng; click Safari → ⌘V ra ảnh cửa sổ không bóng, không lẫn lớp phủ; click nền → ảnh cả màn hình.

---

### Task 9: ⌥⌘6 — chụp cuộn trang

**Files:**
- Create: `Sources/ClipKeeper/Screenshot/ScrollCaptureSession.swift`
- Modify: `CaptureCoordinator.swift`

**Interfaces — Consumes:** Task 4 (`ScrollStitcher`), Task 5 (`ScreenCapturer.captureRect`), Task 6 (overlay mode `.scrolling` trả `.region`).
Hành vi: chọn vùng bằng lớp phủ `.scrolling` → đóng lớp phủ → panel viền (không nền, `ignoresMouseEvents = true`, viền 2pt `Theme.accent` bao quanh vùng, nằm **ngoài** vùng 2pt) + HUD nhỏ dưới vùng (`KeyablePanel`, nhận ↩/Esc, có nút "Xong" "Huỷ"): "Đang chụp cuộn — cuộn xuống từ từ · \(height) px". Timer 0,16 s gọi `captureRect` (bỏ qua lượt nếu lượt trước chưa xong) → `stitcher.add`; `.noMatch` → HUD hiện "Cuộn chậm lại" 1,5 s; `.reachedLimit` → tự kết thúc. Xong → `makeImage` → `finalize` → `copy` → toast "Đã copy ảnh cuộn \(h) px". Huỷ → không copy.

- [ ] **Step 1:** Cài đặt; `swift build`, `swift test` xanh.
- [ ] **Step 2 (tay):** ⌥⌘6 trên một trang web dài, cuộn từ từ → ↩ → ⌘V: ảnh liền mạch, không lặp header dính; cuộn nhanh → HUD nhắc; Esc → không copy.

---

### Task 10: Tab "Chụp màn hình" trong Cài đặt + README

**Files:**
- Create: `Sources/ClipKeeper/UI/ScreenshotSettingsView.swift`
- Modify: `Sources/ClipKeeper/UI/SettingsView.swift` (thêm tab `Label("Chụp màn hình", systemImage: "camera.viewfinder")` sau "Phím tắt")
- Modify: `README.md` (mục tính năng, bảng phím tắt toàn cục, quyền Ghi màn hình, checklist tay của Task 5–9)

Nội dung tab: thư mục lưu (đường dẫn + nút "Chọn…" `NSOpenPanel` chọn thư mục + "Mở"); Watermark: bật/tắt, ô chữ, ảnh logo (chọn file PNG/JPEG, nút xoá), vị trí (Picker 5 giá trị: "Trên trái", "Trên phải", "Dưới trái", "Dưới phải", "Giữa"), độ mờ (Slider 0.1–1), xem trước nhỏ (ảnh mẫu 320×180 xám qua `ScreenshotComposer.applyWatermark`).

- [ ] **Step 1:** Cài đặt; `swift build`, `swift test` xanh.
- [ ] **Step 2 (tay):** bật watermark chữ "© ClipKeeper" góc dưới phải → ⌥⌘5 → ảnh có watermark; tắt → không có; ghép ảnh/ghim/OCR không có watermark.
