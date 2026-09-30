# ClipKeeper Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Clipboard manager macOS menu-bar app chạy local (thay CleanClip): lịch sử + tìm kiếm, Paste Stack, ghim/snippet, biến đổi văn bản, ảnh/file.

**Architecture:** Swift Package 2 target: `ClipKeeperCore` (logic thuần + GRDB, có unit test) và `ClipKeeper` (AppKit/SwiftUI: watcher, panel, paste, hotkey). `build.sh` gói thành `.app` giống DiskScope.

**Tech Stack:** Swift 6.3 toolchain (language mode 5), SwiftUI + AppKit, GRDB.swift 7 (SQLite/FTS5), KeyboardShortcuts 2, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-09-30-clipkeeper-design.md`

## Global Constraints

- macOS 14+, `LSUIElement = true`, bundle id `com.laivanson.clipkeeper`.
- Dữ liệu: `~/Library/Application Support/ClipKeeper/` (`clips.sqlite`, `Images/`).
- Marker pasteboard của app: `com.clipkeeper.own`.
- Giới hạn: text 1 MB (cắt), ảnh 20 MB (bỏ), lịch sử mặc định 1.000 mục chưa ghim.
- Poll pasteboard 0.3s; paste gửi ⌘V sau 50ms; Paste Stack nạp mục kế sau 150ms.
- Phím mặc định: ⇧⌘V panel, ⌃⇧⌘V Paste Stack, ⌥⌘V paste mục kế.
- UI tiếng Việt. Không `try!`/force unwrap trên dữ liệu ngoài.

## Review Focus

1. Tìm kiếm với query chứa ký tự FTS đặc biệt (`"`, `*`, `-`, `(`) → không lỗi, fallback LIKE. (Task 4: `searchWithSpecialCharacters`)
2. Copy lại nội dung đã có (kể cả mục đã ghim) → không tạo trùng, mục đó lên đầu, vẫn giữ ghim. (Task 4: `dedupeKeepsPin`)
3. Prune không bao giờ xoá mục ghim và luôn xoá PNG của mục bị prune. (Task 4: `prunePreservesPinnedAndDeletesImages`)
4. Chuỗi rỗng/chỉ khoảng trắng copy vào → không lưu mục rỗng. (Task 3: `ignoresWhitespaceOnlyText`)
5. Tìm "dd" / "đ" và chữ hoa có dấu: "ĐỊA CHỈ" tìm được bằng "dia chi". (Task 1 + Task 4: `searchFoldsVietnamese`)

---

### Task 1: Scaffold package + VietnameseFolding + TextTransform

**Files:** Create `Package.swift`, `Sources/ClipKeeperCore/Text/VietnameseFolding.swift`, `Sources/ClipKeeperCore/Text/TextTransform.swift`, `Tests/ClipKeeperCoreTests/TextTests.swift`, placeholder `Sources/ClipKeeper/main` app entry (Task 5 fills).

**Produces:**
- `enum VietnameseFolding { static func fold(_ s: String) -> String }` — bỏ dấu, `đ/Đ→d`, lowercase.
- `enum TextTransform: String, CaseIterable, Identifiable { plainText, trim, removeBlankLines, joinLines, upper, lower, titleCase, sentenceCase, removeDiacritics, urlEncode, urlDecode, prettyJSON; var title: String; func apply(_ s: String) -> TransformResult }`
- `struct TransformResult: Equatable { let text: String; let warning: String? }`

- [ ] Viết test: fold ("Địa Chỉ ĐƯỜNG" → "dia chi duong", emoji giữ nguyên, rỗng); mỗi transform 1 case + rỗng; prettyJSON lỗi trả nguyên chuỗi + warning "JSON không hợp lệ"; titleCase tiếng Việt; sentenceCase "xin chào. tạm biệt" → "Xin chào. Tạm biệt".
- [ ] `swift test` → FAIL (chưa có symbol).
- [ ] Implement.
- [ ] `swift test` → PASS. Commit `feat: add text folding and transforms`.

### Task 2: PasteStack

**Files:** `Sources/ClipKeeperCore/Paste/PasteStack.swift`, `Tests/ClipKeeperCoreTests/PasteStackTests.swift`

**Produces:** `struct PasteStack<Element> { enum Order { case fifo, lifo }; var order: Order; var count: Int; var isEmpty: Bool; var items: [Element]; func peek() -> Element?; mutating func push(_:); mutating func next() -> Element?; mutating func clear() }` — value type (không mutate ngầm, dùng `mutating` rõ ràng).

- [ ] Test: fifo thứ tự A,B,C; lifo C,B,A; next trên rỗng = nil; peek không lấy ra; clear; đổi order giữa chừng áp dụng cho lần next kế.
- [ ] FAIL → implement → PASS. Commit `feat: add paste stack queue`.

### Task 3: PasteboardSnapshot + CapturePolicy

**Files:** `Sources/ClipKeeperCore/Capture/PasteboardSnapshot.swift`, `Sources/ClipKeeperCore/Capture/CapturePolicy.swift`, `Sources/ClipKeeperCore/Models/ClipKind.swift`, `Tests/ClipKeeperCoreTests/CapturePolicyTests.swift`

**Produces:**
- `enum ClipKind: String, Codable, CaseIterable { text, richText, image, file, url }`
- `struct PasteboardSnapshot { types: Set<String>; string: String?; rtf: Data?; html: Data?; png: Data?; imageSize: CGSize?; fileURLs: [URL]; sourceBundleID: String?; sourceAppName: String? }`
- `struct CaptureSettings { isPaused: Bool; ignoredBundleIDs: Set<String>; static let defaultIgnored: Set<String> }`
- `struct CapturedClip: Equatable { kind; plainText; richData: Data?; richType: String?; png: Data?; imageSize; filePaths: [String]; sourceBundleID; sourceAppName; contentHash: String }`
- `enum CaptureDecision: Equatable { case capture(CapturedClip), skip(SkipReason) }`, `enum SkipReason { paused, concealed, ownWrite, ignoredApp, empty, imageTooLarge }`
- `enum CapturePolicy { static let ownMarkerType = "com.clipkeeper.own"; static let maxTextBytes = 1_048_576; static let maxImageBytes = 20_971_520; static func evaluate(_: PasteboardSnapshot, settings: CaptureSettings) -> CaptureDecision }`
- Hash: SHA-256 (CryptoKit) của `kind + nội dung chính` (text/ảnh bytes/đường dẫn file).

- [ ] Test: concealed/transient/autogenerated → skip; own marker → skip; ignored app → skip; paused → skip; `ignoresWhitespaceOnlyText`; text > 1MB cắt đúng 1MB không vỡ ký tự; ảnh > 20MB skip; file ưu tiên hơn string; ảnh ưu tiên hơn string; "https://topid.vn" → url; "https://a.com b" → text; có rtf → richText; cùng nội dung → cùng hash.
- [ ] FAIL → implement → PASS. Commit `feat: add capture policy`.

### Task 4: Database, ClipStore, ImageStore

**Files:** `Sources/ClipKeeperCore/Models/ClipItem.swift`, `Sources/ClipKeeperCore/Storage/Database.swift`, `.../ImageStore.swift`, `.../ClipStore.swift`, `Tests/ClipKeeperCoreTests/ClipStoreTests.swift`

**Produces:**
- `struct ClipItem: Codable, FetchableRecord, MutablePersistableRecord, Identifiable, Equatable` (cột như spec + `searchText` = fold(plainText + " " + title + " " + folder)).
- `enum AppDatabase { static func makeQueue(at url: URL) throws -> (DatabaseQueue, recoveredFromCorruption: Bool); static func makeInMemory() throws -> DatabaseQueue; static var migrator: DatabaseMigrator }`
- `final class ImageStore { init(directory: URL); func save(_ png: Data) throws -> String; func url(for name: String) -> URL; func delete(_ name: String) }`
- `enum ClipFilter { all, text, image, file, link, pinned }`
- `final class ClipStore { init(db: DatabaseQueue, images: ImageStore); var historyLimit: Int; func insert(_ clip: CapturedClip, now: Date = .now) throws -> ClipItem; func search(_ query: String, filter: ClipFilter, limit: Int = 200) throws -> [ClipItem]; func markUsed(id:now:) throws; func setPinned(id:_:) throws; func updatePin(id:title:folder:) throws; func delete(id:) throws; func clearHistory(keepPinned: Bool = true) throws; func prune() throws; func folders() throws -> [String]; func item(id:) throws -> ClipItem? }`

- [ ] Test (in-memory DB + temp dir): insert; `dedupeKeepsPin`; `prunePreservesPinnedAndDeletesImages` (limit 3, 5 mục, 1 ghim); `searchFoldsVietnamese`; prefix match "topi" → "topid"; `searchWithSpecialCharacters`; filter image/pinned/link; pinned sort folder,title; updatePin cập nhật searchText; clearHistory giữ ghim; delete xoá PNG; DB file hỏng → đổi tên `.corrupt-` và tạo mới.
- [ ] FAIL → implement → PASS. Commit `feat: add clip store with FTS5 search`.

### Task 5: App shell — menu bar, watcher, build

**Files:** `Sources/ClipKeeper/App/ClipKeeperApp.swift`, `App/AppDelegate.swift`, `App/AppModel.swift`, `App/Settings+Keys.swift`, `Capture/ClipboardWatcher.swift`, `Hotkey/Shortcuts.swift`, `Resources/Info.plist`, `Tools/make_icon.swift`, `build.sh`

- `ClipboardWatcher(pasteboard:, interval: 0.3, onChange: (PasteboardSnapshot) -> Void)` đọc NSPasteboard → snapshot (ảnh TIFF → PNG).
- `AppModel` (@Observable, @MainActor): giữ `ClipStore`, `CaptureSettings` từ UserDefaults, xử lý snapshot → insert (background) → `revision += 1`.
- MenuBarExtra: Mở lịch sử · Paste Stack · Tạm dừng ghi · Settings… · Thoát.
- [ ] `./build.sh` build thành công, app hiện icon menu bar, copy text → DB có dòng (kiểm tra `sqlite3`). Commit `feat: add menu bar app shell and clipboard watcher`.

### Task 6: Panel + PasteService

**Files:** `UI/PanelController.swift`, `UI/HistoryPanelView.swift`, `UI/ClipRowView.swift`, `UI/PreviewView.swift`, `UI/PanelViewModel.swift`, `Paste/PasteService.swift`

- NSPanel non-activating (subclass `canBecomeKey = true`), giữa màn hình chứa chuột, ẩn khi resign key / Esc.
- Phím: ↑↓ ↩ ⇧↩ ⌘1…9 ⌘P ⌘⌫ ⌘←/⌘→ Esc (qua `NSEvent.addLocalMonitorForEvents` trong panel).
- `PasteService.paste(item:, asPlainText:, transform:)`: ghi pasteboard + own marker → ẩn panel → 50ms → CGEvent ⌘V nếu `AXIsProcessTrusted()`, ngược lại banner.
- [ ] Build + thử tay: ⇧⌘V mở panel, tìm, ↩ paste vào TextEdit. Commit `feat: add history panel and paste service`.

### Task 7: Pin editor + Transform menu

**Files:** `UI/PinEditorView.swift`, `UI/TransformMenu.swift`, sửa `HistoryPanelView.swift`, `PanelViewModel.swift`
- ⌘E sheet sửa title/folder (combobox thư mục có sẵn). ⌘K popover list `TextTransform.allCases` có ô lọc, ↩ áp dụng + paste; hiển thị warning nếu có.
- [ ] Build + thử tay. Commit `feat: add pin editor and transform menu`.

### Task 8: Paste Stack controller + HUD

**Files:** `Paste/PasteStackController.swift`, `UI/StackHUDView.swift`, `UI/HUDWindow.swift`
- Bật: tạo `PasteStack<ClipItem>`, AppModel push mục mới → set pasteboard về `peek()`.
- CGEventTap `.listenOnly` keyDown, keyCode 9 + ⌘ → sau 150ms `next()` rồi set pasteboard `peek()`; hết → tắt.
- Fallback ⌥⌘V: `next()` + PasteService.
- [ ] Build + thử tay 3 mục. Commit `feat: add paste stack mode`.

### Task 9: Settings

**Files:** `UI/SettingsView.swift`
- Tabs Chung / Phím tắt / Riêng tư / Paste Stack / Quyền như spec §6. Launch at login `SMAppService.mainApp`.
- [ ] Build + thử tay. Commit `feat: add settings`.

### Task 10: README, checklist, review

- README (cách chạy, quyền, checklist test tay), `swift test` toàn bộ, code-reviewer toàn nhánh, sửa CRITICAL/HIGH, `./build.sh --install`. Commit `docs: add README`.
