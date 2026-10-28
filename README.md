# ClipKeeper

Clipboard manager macOS native (SwiftUI + AppKit), chạy **local** trên menu bar, dùng cá nhân —
thay thế CleanClip (trả phí). Dữ liệu chỉ nằm trên máy, không sync, không mạng.

## Tính năng

- **Lịch sử + tìm kiếm** — ⇧⌘V mở panel giữa màn hình; gõ tìm (không dấu vẫn ra: "dia chi" → "Địa chỉ"),
  lọc Tất cả · Text · Ảnh · File · Link · Ghim, xem trước bên phải.
- **Paste thẳng** — ↩ dán vào app đang dùng, ⇧↩ dán plain text, ⌘1…9 dán nhanh.
- **Ghim / snippet** — ⌘P hoặc nút 📌 trên từng dòng để ghim, ⌘E đặt tên + thư mục; tab Ghim nhóm theo thư mục.
  Mục ghim không bao giờ bị dọn.
- **Thêm mục ghim gõ tay** — ⌘N (hoặc nút "Thêm mục ghim" ở tab Ghim): nhập tên, thư mục, nội dung — tiện cho
  số tài khoản, template trả lời… mà không cần copy trước.
- **Biến đổi văn bản** — ⌘K: plain text, trim, xoá dòng trống, gộp 1 dòng, HOA/thường/Title/đầu câu,
  bỏ dấu tiếng Việt, URL encode/decode, format JSON.
- **Paste Stack** — ⌃⇧⌘V bật; copy nhiều thứ liên tiếp rồi ⌘V, ⌘V, ⌘V để dán lần lượt (FIFO/LIFO). HUD góc phải-dưới.
- **Split Copy** — bôi đen đoạn nhiều dòng, ⌃⇧⌘C: mỗi dòng thành một mục (vào Paste Stack nếu đang bật → điền form).
- **Gộp (Merge)** — ⇧↑↓ hoặc ⌘-click chọn nhiều mục, ⌘M gộp với xuống dòng / dấu phẩy / khoảng trắng / tab rồi dán.
- **Sửa nội dung** — ⌘⇧E sửa text/link đã lưu (trùng mục khác thì tự gộp).
- **Tab "App này"** — lịch sử chỉ của app đang dùng; có thể đặt làm tab mặc định.
- **Ảnh & file** — lưu ảnh chụp màn hình/ảnh copy (PNG riêng), file copy từ Finder.
- **Riêng tư** — bỏ qua nội dung đánh dấu concealed/transient (1Password, Bitwarden, Keychain…),
  danh sách app bị chặn, tạm dừng ghi.
- Giữ tối đa 1.000 mục chưa ghim, tuỳ chọn tự xoá mục cũ hơn 7/30/90 ngày (hỏi xác nhận trước khi xoá).
  Text > 1 MB bị cắt, ảnh > 20 MB bỏ qua.

## Chạy

```bash
./build.sh --install --open   # build + cài vào /Applications + mở (khuyên dùng)
./build.sh --open             # build + mở từ thư mục dự án
swift test                    # 136 unit test cho ClipKeeperCore
```

App ký bằng chứng chỉ **Apple Development** trên máy (nếu có) nên quyền Accessibility không mất sau mỗi lần build.
Không có chứng chỉ → ký ad-hoc, có thể phải cấp lại quyền sau mỗi lần build.

## Quyền Accessibility (cần để tự paste)

Lần đầu mở, macOS hỏi quyền. Nếu lỡ bỏ qua: **System Settings → Privacy & Security → Accessibility → bật ClipKeeper**
(hoặc Cài đặt → tab Quyền). Không có quyền: chọn mục vẫn copy vào clipboard, bạn tự bấm ⌘V; Paste Stack dùng ⌥⌘V.

"Mở cùng macOS" chỉ hoạt động khi app nằm trong `/Applications` (`./build.sh --install`).

## Phím tắt

| Toàn cục | |
|---|---|
| ⇧⌘V | Mở/đóng panel lịch sử |
| ⌃⇧⌘V | Bật/tắt Paste Stack |
| ⌥⌘V | Paste mục kế tiếp trong Stack (dự phòng) |
| ⌃⇧⌘C | Split Copy (không dùng ⌘⇧C để khỏi chiếm phím Inspect của Chrome/Brave) |

| Trong panel | |
|---|---|
| ↑ ↓ | Chọn |
| ⇧↑ ⇧↓ / ⌘-click | Chọn nhiều |
| ⌘M | Gộp các mục đã chọn |
| ⌘⇧E | Sửa nội dung (⌘↩ lưu) |
| ⌘N | Thêm mục ghim mới (gõ tay) |
| ↩ / ⇧↩ | Paste / paste plain text |
| ⌘1…9 | Paste mục thứ N |
| ⌘K | Biến đổi văn bản |
| ⌘P / ⌘E | Ghim / đặt tên + thư mục |
| ⌘⌫ | Xoá mục (khi ô tìm trống; đang gõ thì là xoá chữ) |
| ⌘← ⌘→ | Đổi tab lọc (khi ô tìm trống) |
| Esc | Xoá ô tìm, bấm lần nữa để đóng |

Đổi phím toàn cục trong Cài đặt → Phím tắt.

## Dữ liệu

`~/Library/Application Support/ClipKeeper/` — `clips.sqlite` (SQLite + FTS5) và `Images/`.
DB hỏng → tự đổi tên thành `clips.sqlite.corrupt-<timestamp>` và tạo mới.

Test UI với dữ liệu riêng (không đụng lịch sử thật) — chỉ có tác dụng ở bản debug, bản release luôn dùng thư mục thật:

```bash
CLIPKEEPER_DATA_DIR=/tmp/ck-test .build/debug/ClipKeeper --show-panel
```

## Checklist test tay

- [ ] ⇧⌘V mở panel trên Chrome, VS Code, Notes, Terminal; Esc đóng; click ra ngoài đóng.
- [ ] Gõ "dia chi" tìm ra mục có "Địa chỉ"; gõ ký tự lạ (`"`, `*`, `(`) không lỗi.
- [ ] ↩ paste đúng vào ô đang nhập; ⇧↩ paste text không định dạng vào Pages/Notes.
- [ ] Chụp màn hình vào clipboard (⌃⇧⌘4) → mục Ảnh có thumbnail; ↩ dán ảnh vào Notes.
- [ ] Copy file trong Finder → mục File; ↩ dán vào Finder/Mail.
- [ ] ⌘K → "Bỏ dấu tiếng Việt" → dán ra chữ không dấu.
- [ ] ⌘P ghim, ⌘E đặt tên "Địa chỉ nhà" + thư mục → tab Ghim nhóm đúng; tìm theo tên được.
- [ ] ⌃⇧⌘V, copy A, B, C → ⌘V ×3 ra A, B, C; stack tự tắt; HUD biến mất.
- [ ] Copy mật khẩu từ 1Password/Passwords → không xuất hiện trong lịch sử.
- [ ] Cài đặt → đổi phím mở panel → phím mới hoạt động, phím cũ hết tác dụng.
- [ ] Bôi đen 3 dòng trong Notes, ⌃⇧⌘C → toast "Đã tách 3 dòng"; bật Stack trước thì ⌘V ×3 ra từng dòng.
- [ ] ⇧↓ chọn 3 mục, ⌘M → "Dấu phẩy" → dán ra "a, b, c".
- [ ] ⌘⇧E sửa một mục, ⌘↩ lưu → nội dung mới, tìm được theo nội dung mới.
- [ ] Rê chuột vào một dòng → hiện 📌, bấm → ghim/bỏ ghim mà không dán, panel không đóng.
- [ ] ⌘N (hoặc nút "Thêm mục ghim" ở tab Ghim) → nhập tên/thư mục/nội dung, ⌘↩ lưu → nhảy sang tab Ghim, chọn sẵn mục mới.
- [ ] Đang ở VS Code mở panel → tab "Visual Studio Code" chỉ có đồ copy từ VS Code.
- [ ] Cài đặt → "Xoá mục cũ hơn 7 ngày" → hỏi xác nhận nếu có mục quá hạn.
- [ ] ⌥⌘5 kéo vùng → ⌘V vào TextEdit ra đúng vùng, đúng độ nét (pixel gốc); click không kéo → không có gì xảy ra, Esc thoát.
- [ ] ⌥⌘5 trên màn hình phụ (nếu có) → đúng vùng, nhãn kích thước hiện theo pixel.
- [ ] ⌥⌘4 kéo vùng có chữ tiếng Việt → ⌘V ra chữ có dấu; vùng không có chữ → "Không tìm thấy chữ".
- [ ] Bấm ⌥⌘5 lần nữa khi lớp phủ đang mở → không mở chồng.
- [ ] Đóng lớp phủ xong ⌘V dán được ngay vào app trước đó (focus không bị cướp).

## Cấu trúc

```
Sources/ClipKeeperCore/   logic thuần, có test: Capture (policy), Storage (GRDB/FTS5, ảnh),
                          Paste (stack), Text (biến đổi, bỏ dấu), Hotkey (combo), Panel (view model)
Sources/ClipKeeper/       AppKit/SwiftUI: App (menu bar, AppModel, prefs), Capture (watcher),
                          Hotkey (Carbon), Paste (PasteService, Paste Stack), UI (panel, HUD, toast, settings)
docs/superpowers/         spec + implementation plan
```

## Phát hành

```bash
./build.sh --release   # → dist/<App>-<version>.zip (+ .sha256) để đăng lên GitHub Releases
```

Phiên bản lấy từ `CFBundleShortVersionString` trong `Resources/Info.plist`. Giấy phép: [MIT](LICENSE).
