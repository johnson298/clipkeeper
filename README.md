# Keeper

**Clipboard, chụp màn hình và quay màn hình cho macOS — trong một app nhỏ trên thanh menu.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

Keeper là app native (SwiftUI + AppKit), chạy hoàn toàn **trên máy bạn**: không tài khoản, không sync, không gửi dữ
liệu đi đâu. Mở bằng một phím tắt, tìm lại mọi thứ đã copy, chụp — vẽ — OCR — quay màn hình mà không cần thêm app nào.

> Trước đây tên là **ClipKeeper**. Bundle ID, thư mục dữ liệu và thư mục lưu mặc định giữ nguyên, nên cập nhật
> từ bản cũ không mất quyền đã cấp hay lịch sử.

---

## Mục lục

- [Tính năng](#tính-năng)
- [Cài đặt](#cài-đặt)
- [Cấp quyền](#cấp-quyền)
- [Phím tắt](#phím-tắt)
- [Dữ liệu & quyền riêng tư](#dữ-liệu--quyền-riêng-tư)
- [Cập nhật & gỡ cài đặt](#cập-nhật--gỡ-cài-đặt)
- [Build từ mã nguồn](#build-từ-mã-nguồn)
- [Đóng góp](#đóng-góp)
- [Giấy phép](#giấy-phép)

## Tính năng

### Clipboard

- **Lịch sử + tìm kiếm** — ⇧⌘V mở panel giữa màn hình; tìm không dấu vẫn ra ("dia chi" → "Địa chỉ"); lọc
  Tất cả · Text · Ảnh · File · Link · Ghim; xem trước bên phải.
- **Paste thẳng** — ↩ dán vào app đang dùng, ⇧↩ dán plain text, ⌘1…9 dán nhanh.
- **Ghim & snippet** — ghim mục hay dùng, đặt tên, xếp thư mục; ⌘N thêm mục ghim gõ tay (số tài khoản, mẫu trả lời…).
  Mục ghim không bao giờ bị dọn.
- **Biến đổi văn bản** (⌘K) — plain text, trim, gộp một dòng, HOA/thường/Title, bỏ dấu tiếng Việt,
  URL encode/decode, format JSON.
- **Paste Stack** (⌃⇧⌘V) — copy nhiều thứ liên tiếp rồi ⌘V, ⌘V, ⌘V để dán lần lượt; tiện điền form.
- **Split Copy** (⌃⇧⌘C) — bôi đen đoạn nhiều dòng, mỗi dòng thành một mục.
- **Gộp** (⌘M) — chọn nhiều mục, gộp bằng xuống dòng / dấu phẩy / khoảng trắng / tab rồi dán.
- **Sửa nội dung** (⌘⇧E), **tab "App này"** — lịch sử riêng của app đang dùng.
- **Ảnh & file** — giữ ảnh copy và file copy từ Finder.

### Chụp màn hình

- ⌥⌘1…6: toàn màn hình, **vùng + vẽ tại chỗ** (mũi tên, khung, chữ, đánh số, làm mờ…), cửa sổ, **OCR** chữ
  tiếng Việt/Anh (offline), vùng nhanh, **chụp cuộn trang**.
- Ảnh vào clipboard + lịch sử; lưu file, in, **ghim ảnh nổi** trên mọi cửa sổ, **ghép ảnh** từ lịch sử,
  **watermark** chữ/logo.

### Quay màn hình (macOS 15+)

- ⌥⌘7: quay vùng / cửa sổ / toàn màn hình; thu **tiếng máy** (không cần driver ảo), mic, **khung camera** tròn.
- Tạm dừng liền mạch; xem lại ngay: cắt đầu/đuôi, chia đoạn, xoá hoặc tua nhanh 1.5×/2×/4× từng đoạn, crop.
- Xuất MP4 / MOV / GIF (≤ 60 s); video lớn hơn 4K tự dùng HEVC để giữ độ phân giải.

## Cài đặt

**Yêu cầu:** macOS 14 Sonoma trở lên (quay màn hình cần macOS 15), Apple Silicon hoặc Intel.

1. Tải **`Keeper-<phiên bản>.dmg`** ở trang [**Releases**](../../releases/latest).
2. Mở file DMG, kéo **Keeper** vào thư mục **Applications**.
3. Mở Keeper từ Applications. Biểu tượng hiện trên thanh menu (app không có icon ở Dock).

### Lần mở đầu tiên: "Apple không thể kiểm tra Keeper…"

Keeper chưa được Apple notarize, nên macOS chặn lần mở đầu. Chọn **một** trong hai cách:

- **Cách 1 — System Settings:** bấm *Done* ở hộp thoại cảnh báo → **System Settings → Privacy & Security** → kéo
  xuống, bấm **Open Anyway** cạnh dòng nói về Keeper → nhập mật khẩu máy.
- **Cách 2 — Terminal:**

  ```bash
  xattr -dr com.apple.quarantine /Applications/Keeper.app
  ```

Chỉ cần làm một lần; các lần sau Keeper mở bình thường.

<details>
<summary>Kiểm tra file tải về (tuỳ chọn)</summary>

Mỗi bản phát hành kèm file `.sha256`. Đặt cùng thư mục với file đã tải rồi chạy:

```bash
shasum -a 256 -c Keeper-<phiên bản>.dmg.sha256   # → Keeper-<phiên bản>.dmg: OK
```

</details>

## Cấp quyền

macOS hỏi từng quyền vào lúc lần đầu cần. Lỡ bỏ qua thì bật lại trong **System Settings → Privacy & Security**,
hoặc trong app: **Cài đặt → tab Quyền** (có nút mở đúng trang).

| Quyền | Dùng để | Không cấp thì |
|---|---|---|
| **Accessibility** | Tự dán vào app đang dùng | Chọn mục vẫn copy vào clipboard, bạn tự bấm ⌘V; Paste Stack dùng ⌥⌘V |
| **Screen & System Audio Recording** | Chụp và quay màn hình, thu tiếng máy | Các phím ⌥⌘1…7 không hoạt động |
| **Microphone** | Thu giọng khi quay | Chỉ thu tiếng máy |
| **Camera** | Khung camera khi quay | Không có khung camera |

Sau khi bật quyền Ghi màn hình, macOS có thể yêu cầu mở lại app.
"Mở cùng macOS" chỉ hoạt động khi Keeper nằm trong `/Applications`.

## Phím tắt

Mọi phím toàn cục đổi được trong **Cài đặt → Phím tắt**.

| Toàn cục | |
|---|---|
| ⇧⌘V | Mở/đóng panel lịch sử |
| ⌃⇧⌘V | Bật/tắt Paste Stack |
| ⌥⌘V | Dán mục kế tiếp trong Stack (dự phòng) |
| ⌃⇧⌘C | Split Copy |
| ⌥⌘1 | Chụp toàn màn hình (màn hình có con trỏ) |
| ⌥⌘2 | Chụp vùng + vẽ tại chỗ |
| ⌥⌘3 | Chụp cửa sổ |
| ⌥⌘4 | OCR: kéo vùng → copy chữ |
| ⌥⌘5 | Chụp vùng nhanh (thả chuột là copy) |
| ⌥⌘6 | Chụp cuộn trang |
| ⌥⌘7 | Quay màn hình; bấm lại khi đang quay để dừng |

<details>
<summary>Trong panel lịch sử</summary>

| | |
|---|---|
| ↑ ↓ | Chọn |
| ⇧↑ ⇧↓ / ⌘-click | Chọn nhiều |
| ↩ / ⇧↩ | Dán / dán plain text |
| ⌘1…9 | Dán mục thứ N |
| ⌘M | Gộp các mục đã chọn |
| ⌘K | Biến đổi văn bản |
| ⌘P / ⌘E | Ghim / đặt tên + thư mục |
| ⌘N | Thêm mục ghim gõ tay |
| ⌘⇧E | Sửa nội dung (⌘↩ lưu) |
| ⌘⌫ | Xoá mục (khi ô tìm trống) |
| ⌘← ⌘→ | Đổi tab lọc (khi ô tìm trống) |
| Esc | Xoá ô tìm; bấm lần nữa để đóng |

</details>

<details>
<summary>Khi chụp vùng + vẽ (⌥⌘2)</summary>

| | |
|---|---|
| ⌘C / ↩ | Copy ảnh (kèm nét vẽ) và đóng |
| ⌘S | Lưu PNG |
| ⌘P | In |
| ⌘Z / ⇧⌘Z | Hoàn tác / làm lại |
| Space + kéo | Dời vùng chọn |
| Esc | Huỷ |

</details>

## Dữ liệu & quyền riêng tư

- Mọi thứ nằm trên máy; Keeper không kết nối mạng.
- Bỏ qua nội dung được đánh dấu mật (1Password, Bitwarden, Keychain, Passwords…); chặn thêm app tuỳ ý; tạm dừng ghi
  bất cứ lúc nào.
- Giữ tối đa 1.000 mục chưa ghim; tuỳ chọn tự xoá mục cũ hơn 7/30/90 ngày. Text > 1 MB bị cắt, ảnh > 20 MB bỏ qua.

| Nội dung | Vị trí |
|---|---|
| Lịch sử (SQLite + FTS5) và ảnh | `~/Library/Application Support/ClipKeeper/` |
| Ảnh chụp đã lưu | `~/Pictures/ClipKeeper/` (đổi được trong Cài đặt) |
| Video đã lưu | `~/Movies/ClipKeeper/` (đổi được trong Cài đặt) |

Cơ sở dữ liệu hỏng thì Keeper tự đổi tên nó thành `clips.sqlite.corrupt-<thời điểm>` và tạo mới.

## Cập nhật & gỡ cài đặt

**Cập nhật:** thoát Keeper (menu → Thoát Keeper), tải DMG mới, kéo đè vào Applications. Lịch sử giữ nguyên.

**Gỡ cài đặt:**

```bash
osascript -e 'quit app id "com.laivanson.clipkeeper"'
rm -rf /Applications/Keeper.app
rm -rf ~/Library/Application\ Support/ClipKeeper ~/Library/Caches/ClipKeeper   # xoá cả lịch sử
defaults delete com.laivanson.clipkeeper                                          # xoá cài đặt
tccutil reset All com.laivanson.clipkeeper                                        # thu hồi các quyền đã cấp
```

## Build từ mã nguồn

Cần Xcode 16 trở lên (hoặc Command Line Tools có Swift 6).

```bash
git clone https://github.com/johnson298/clipkeeper.git
cd clipkeeper
./build.sh --install --open   # build, cài vào /Applications và mở
```

| Lệnh | |
|---|---|
| `./build.sh` | Build và đóng gói `./Keeper.app` |
| `./build.sh --open` | … rồi mở từ thư mục dự án |
| `./build.sh --install` | … rồi chép vào `/Applications` |
| `./build.sh --release` | Build universal (arm64 + x86_64), tạo bộ cài `dist/Keeper-<ver>.dmg`, `.zip` và checksum |
| `swift test` | Chạy unit test của `ClipKeeperCore` |

Nếu máy có chứng chỉ **Apple Development**, app được ký bằng nó nên quyền đã cấp giữ nguyên qua các lần build;
không có thì ký ad-hoc và có thể phải cấp lại quyền sau mỗi lần build.

Chạy bản debug với dữ liệu riêng, không đụng lịch sử thật (bản release luôn dùng thư mục thật):

```bash
swift build
CLIPKEEPER_DATA_DIR=/tmp/keeper-test .build/debug/ClipKeeper --show-panel
```

### Cấu trúc

```
Sources/ClipKeeperCore/   Logic thuần, có unit test: lưu trữ (GRDB/FTS5), chính sách ghi, Paste Stack,
                          biến đổi văn bản, phím tắt, chú thích ảnh, dựng & xuất video
Sources/ClipKeeper/       App AppKit/SwiftUI: thanh menu, theo dõi clipboard, dán, panel, chụp, quay, cài đặt
Tests/                    Unit test (swift-testing + XCTest)
Resources/Info.plist      Phiên bản, bundle ID, mô tả quyền
Tools/make_icon.swift     Vẽ icon app lúc build
docs/                     Thiết kế, kế hoạch triển khai, checklist test tay
```

### Phát hành

1. Tăng `CFBundleShortVersionString` (và `CFBundleVersion`) trong `Resources/Info.plist`; ghi lại thay đổi trong
   [CHANGELOG.md](CHANGELOG.md).
2. Chạy `swift test` và [checklist test tay](docs/manual-testing.md).
3. `./build.sh --release`, rồi đăng lên GitHub Releases:

   ```bash
   gh release create v<ver> dist/Keeper-<ver>.dmg dist/Keeper-<ver>.zip dist/Keeper-<ver>.*.sha256 \
     --title "Keeper <ver>" --notes-file <ghi-chú>.md
   ```

## Đóng góp

Báo lỗi hoặc đề xuất qua [Issues](../../issues) — ghi rõ phiên bản macOS, phiên bản Keeper (Finder → Applications → chọn Keeper →
⌘I) và các bước tái hiện. Pull request: giữ logic mới trong `ClipKeeperCore` kèm test, chạy `swift test` trước khi gửi,
commit theo dạng `feat: …` / `fix: …` / `docs: …`.

## Giấy phép

[MIT](LICENSE) © 2026 johnson298
