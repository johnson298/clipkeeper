# Keeper

Clipboard, chụp màn hình và quay màn hình cho macOS — native (SwiftUI + AppKit), chạy **local** trên menu bar,
dùng cá nhân. Dữ liệu chỉ nằm trên máy, không sync, không mạng.

> Trước đây tên là **ClipKeeper**. Chỉ đổi tên hiển thị: bundle ID, thư mục dữ liệu, thư mục lưu mặc định
> (`~/Pictures/ClipKeeper`, `~/Movies/ClipKeeper`) và tên trong code giữ nguyên, nên quyền đã cấp và lịch sử không mất.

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
- **Chụp màn hình** — ⌥⌘1…6: toàn màn hình, vùng + vẽ tại chỗ (⌥⌘2, kiểu Lightshot), cửa sổ, OCR (copy chữ
  tiếng Việt/Anh, offline), vùng nhanh, cuộn trang. Ảnh vào clipboard + lịch sử; lưu file, in, **ghim ảnh nổi**
  trên mọi cửa sổ; **ghép ảnh** từ lịch sử (⌘M khi chọn ≥ 2 ảnh); **watermark** chữ/logo (Cài đặt → Chụp màn hình).
- **Quay màn hình** (macOS 15+) — ⌥⌘7: quay vùng / cửa sổ / toàn màn hình, thu **tiếng máy** (không cần driver ảo),
  mic, khung camera tròn góc phải dưới; tạm dừng liền mạch. Dừng → cửa sổ xem lại: cắt đầu/đuôi, chia đoạn rồi xoá
  hoặc tăng tốc 1.5×/2×/4× từng đoạn, crop; lưu MP4 / MOV / GIF (≤ 60 s) vào `~/Movies/ClipKeeper`.
- **Riêng tư** — bỏ qua nội dung đánh dấu concealed/transient (1Password, Bitwarden, Keychain…),
  danh sách app bị chặn, tạm dừng ghi.
- Giữ tối đa 1.000 mục chưa ghim, tuỳ chọn tự xoá mục cũ hơn 7/30/90 ngày (hỏi xác nhận trước khi xoá).
  Text > 1 MB bị cắt, ảnh > 20 MB bỏ qua.

## Chạy

```bash
./build.sh --install --open   # build + cài vào /Applications + mở (khuyên dùng)
./build.sh --open             # build + mở từ thư mục dự án
swift test                    # unit test cho ClipKeeperCore
```

App ký bằng chứng chỉ **Apple Development** trên máy (nếu có) nên quyền Accessibility không mất sau mỗi lần build.
Không có chứng chỉ → ký ad-hoc, có thể phải cấp lại quyền sau mỗi lần build.

## Quyền Accessibility (cần để tự paste)

Lần đầu mở, macOS hỏi quyền. Nếu lỡ bỏ qua: **System Settings → Privacy & Security → Accessibility → bật Keeper**
(hoặc Cài đặt → tab Quyền). Không có quyền: chọn mục vẫn copy vào clipboard, bạn tự bấm ⌘V; Paste Stack dùng ⌥⌘V.

"Mở cùng macOS" chỉ hoạt động khi app nằm trong `/Applications` (`./build.sh --install`).

## Quyền Ghi màn hình (cần để chụp màn hình)

Lần đầu chụp, macOS hỏi quyền. Nếu lỡ bỏ qua: **System Settings → Privacy & Security → Screen & System Audio Recording →
bật Keeper** (hoặc Cài đặt → tab Quyền), rồi mở lại app nếu macOS yêu cầu. Không có quyền: các phím ⌥⌘1…7 không chụp/quay được.

Quay màn hình còn dùng **Micro** và **Camera** — macOS chỉ hỏi khi bạn bật mic (menu Âm thanh) hoặc camera (menu Camera) trên thanh chuẩn bị quay lần đầu.
Bị từ chối thì nút tự tắt, có nút mở đúng trang System Settings (hoặc Cài đặt → tab Quyền).

## Phím tắt

| Toàn cục | |
|---|---|
| ⇧⌘V | Mở/đóng panel lịch sử |
| ⌃⇧⌘V | Bật/tắt Paste Stack |
| ⌥⌘V | Paste mục kế tiếp trong Stack (dự phòng) |
| ⌃⇧⌘C | Split Copy (không dùng ⌘⇧C để khỏi chiếm phím Inspect của Chrome/Brave) |
| ⌥⌘1 | Chụp toàn màn hình (màn hình đang có con trỏ) |
| ⌥⌘2 | Chụp vùng + vẽ tại chỗ |
| ⌥⌘3 | Chụp cửa sổ (rê chuột, click) |
| ⌥⌘4 | OCR: kéo vùng → copy chữ |
| ⌥⌘5 | Chụp vùng nhanh: thả chuột là copy |
| ⌥⌘6 | Chụp cuộn trang |
| ⌥⌘7 | Quay màn hình; bấm lại khi đang quay = dừng |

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

| Trong lớp phủ ⌥⌘2 | |
|---|---|
| ⌘C / ↩ | Copy ảnh (đã vẽ) và đóng |
| ⌘S | Lưu PNG vào thư mục ảnh chụp |
| ⌘P | In |
| ⌘Z / ⇧⌘Z | Hoàn tác / làm lại nét vẽ |
| Space + kéo | Di chuyển vùng chọn |
| Esc | Huỷ |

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
- [ ] ⌥⌘6 trên một trang web dài, chọn vùng, cuộn từ từ → ↩ → ⌘V: ảnh liền mạch, không lặp header dính.
- [ ] ⌥⌘6 cuộn quá nhanh → HUD nhắc "Cuộn chậm lại"; kẹt quá ~1 s → "Cuộn ngược lên một chút", cuộn lên lại thì ghép tiếp; Esc / "Huỷ" → không copy gì; HUD/viền không lọt vào ảnh; chữ trên HUD không bị cắt khi số px tăng / dòng nhắc hiện.
- [ ] ⌥⌘6 trong Chrome có thanh cuộn overlay (hiện khi cuộn) và trên một danh sách có hover (con trỏ đứng yên trên danh sách) → vẫn ghép liền mạch, không báo "Cuộn chậm lại" liên tục.
- [ ] ⌥⌘6 cuộn tới giới hạn 20.000 px → tự kết thúc, toast "Đã copy ảnh cuộn 20000 px"; app không đơ lâu (con trỏ không quay cầu vồng) khi ↩ / lúc copy.
- [ ] ⌥⌘6 rồi ↩ ở bàn phím số (Enter) → kết thúc chụp, app bên dưới không nhận phím.
- [ ] ⌥⌘6 trong app chat: ↩ chỉ kết thúc chụp, không gửi tin nhắn; Esc không dừng tải trang; Space/PgDn vẫn cuộn trang bên dưới; ↩ ngay sau khi bắt đầu vẫn ra ảnh.
- [ ] Bấm ⌥⌘5 lần nữa khi lớp phủ đang mở → không mở chồng.
- [ ] Đóng lớp phủ xong ⌘V dán được ngay vào app trước đó (focus không bị cướp).
- [ ] ⌥⌘2 → kéo vùng → kéo mũi tên ngay (không cần chọn công cụ) → ↩ → ⌘V vào chat: có mũi tên, đúng độ nét.
- [ ] ⌥⌘2: thử đủ 9 công cụ, đổi màu/độ dày, ⌘Z / ⇧⌘Z; đánh số 1-2-3; làm mờ che được chữ.
- [ ] ⌥⌘2 công cụ Chữ: gõ tiếng Việt có dấu bằng Telex, ↩ xuống dòng, Esc/click ra ngoài chốt — chữ không nhảy chỗ khi chốt; ⌘C khi đang gõ chỉ copy chữ trong ô.
- [ ] ⌥⌘2: giữ Space + kéo trong vùng → dời vùng (nét vẽ đứng yên); kéo tay nắm đổi kích thước; thanh công cụ bám theo; click nhầm ngoài vùng không mất vùng.
- [ ] ⌥⌘2: ⌘S → file trong `~/Pictures/ClipKeeper`; ⌘P → hộp thoại in.
- [ ] ⌥⌘2 → nút ghim → ảnh nổi đúng chỗ vùng chọn; kéo dời, cuộn phóng/thu, double-click hoặc Esc đóng; chuột phải Copy/Lưu/Đóng.
- [ ] Mở lại ⌥⌘2 → nhớ công cụ/màu/độ dày lần trước.
- [ ] ⌥⌘3 rê qua các cửa sổ → khung xanh + nhãn tên app đúng cửa sổ trên cùng dưới con trỏ (thử cả màn hình phụ).
- [ ] ⌥⌘3 click Safari → ⌘V ra ảnh cửa sổ không bóng, không lẫn lớp phủ; click vào nền (chỗ không có cửa sổ) → ảnh cả màn hình đó; Esc huỷ.
- [ ] Cài đặt → Chụp màn hình → bật watermark chữ "© Keeper" góc dưới phải (xem trước đổi theo) → ⌥⌘5 → ảnh có watermark; tắt → không có; ghép ảnh/ghim/OCR không có watermark.
- [ ] Cài đặt → Chụp màn hình → "Chọn…" thư mục, "Mở" mở Finder; chọn logo PNG, "Xoá" bỏ logo.
- [ ] ⌥⌘1 → toast "Đã copy ảnh màn hình", ⌘V ra đúng màn hình đang có con trỏ (thử con trỏ sát mép trên màn hình phụ).
- [ ] Thu hồi quyền Ghi màn hình (Cài đặt hệ thống → Quyền riêng tư) → ⌥⌘5 → toast "Cần quyền Ghi màn hình" + nút "Mở cài đặt" mở đúng trang; không hiện lớp phủ đen.
- [ ] Bấm ⌥⌘2 / ⌥⌘5 → lớp phủ hiện gần như tức thì (< ~300 ms), kể cả khi cắm 2 màn hình.
- [ ] Chụp 2 ảnh, mở panel, ⇧↓ chọn cả hai, ⌘M → "Dọc" → ảnh ghép mới đầu lịch sử, ↩ dán ra ảnh ghép.
- [ ] ⌥⌘2 trên màn hình phụ khác tỉ lệ (vd. màn ngoài 1× + Retina 2×) → ghim → ảnh nổi đúng chỗ, đúng kích thước; copy ra đúng độ nét.
- [ ] Bật "Tạm dừng ghi clipboard" → ⌥⌘5 → ⌘V dán được ảnh nhưng lịch sử không có mục mới.
- [ ] Menu thanh menu → "Chụp màn hình" → đủ 6 mục kèm phím tắt, mỗi mục chạy đúng kiểu chụp.
- [ ] Watermark bật, ⌥⌘6 ảnh rất dài → watermark cỡ vừa phải (theo cạnh ngắn), không tràn mép; ⌘P in xong → focus quay lại app trước đó.
- [ ] ⌥⌘7 → thanh chuẩn bị ở cạnh trên màn hình có chuột; kéo vùng → ↩ (hoặc "Quay") → đếm ngược 3-2-1 → viền + HUD; phát nhạc → ⌥⌘7 dừng → cửa sổ "Xem lại video" có tiếng; viền/HUD/đếm ngược không có trong video.
- [ ] ⌥⌘7 chế độ "Cửa sổ" (click một cửa sổ) và "Toàn màn hình" (click một màn hình) → video đúng khung, đúng độ nét gốc; thử cả màn hình phụ.
- [ ] Đang quay bấm ⏸ trên HUD, đổi nội dung màn hình, phát âm thanh, rồi ▶ → video liền mạch, không có đoạn lúc tạm dừng, hình sau khi tiếp tục là nội dung mới; HUD không bị cắt chữ.
- [ ] Menu Âm thanh ▾ → chọn "Tiếng máy + Mic" lần đầu → macOS hỏi quyền; từ chối → về "Chỉ tiếng máy" + toast "Mở cài đặt". Cho phép → lưu MP4 → nghe được cả giọng lẫn tiếng máy, giọng khớp hình (file chỉ có 1 track âm thanh).
- [ ] Menu Âm thanh ▾ → mục Micro liệt kê các mic đang cắm (AirPods, mic USB…); chọn một mic → bản quay dùng đúng mic đó. Rút mic đã chọn rồi mở lại ⌥⌘7 → về "Mặc định".
- [ ] Menu Camera ▾ → chọn camera → khung tròn hiện ngay ở góc phải dưới màn hình lúc đang chọn vùng, ảnh lật gương, kéo đi được; đổi camera giữ nguyên vị trí khung.
- [ ] Kéo khung camera vào trong vùng sẽ quay → khi quay giữ đúng chỗ đó; để ngoài vùng → tự về góc phải dưới vùng quay. Khung camera CÓ trong video. Huỷ (Esc) ở bước chuẩn bị → khung camera đóng.
- [ ] Đang quay có camera → nút camera ▾ trên HUD: "Ẩn camera" → khung biến mất (đèn camera tắt), đoạn đó trong video không có camera; "Hiện camera" → có lại. Chọn camera khác → khung đổi hình ngay, video không mất khung camera.
- [ ] Esc lúc chuẩn bị và lúc đếm ngược (kể cả khi đang click sang app khác) → huỷ, không để lại cửa sổ nào; ✕ Huỷ trên HUD khi đã quay > 5 s → hỏi xác nhận.
- [ ] Rút màn hình phụ / chọn "Dừng chia sẻ" trên thanh menu macOS khi đang quay → vẫn mở cửa sổ xem lại với phần đã quay + toast "Quay bị dừng".
- [ ] Cửa sổ xem lại: Space phát/dừng; S chia tại đầu phát; click đoạn → ⌫ xoá/khôi phục, menu Tốc độ 2× → thời lượng đổi đúng; kéo hai tay nắm vàng cắt đầu/đuôi (click không kéo không đổi gì); Crop → kéo tay nắm, nhãn "W × H"; ⌘Z / ⇧⌘Z.
- [ ] Lưu MP4 / MOV / GIF → file trong `~/Movies/ClipKeeper` (hoặc thư mục đã chọn ở Cài đặt → Quay màn hình), toast "Đã lưu video" → "Mở thư mục" chọn sẵn file; GIF > 60 s → nút Lưu tắt kèm lời nhắc.
- [ ] Đóng cửa sổ xem lại khi chưa lưu → "Bỏ video vừa quay?"; Bỏ → cửa sổ đóng, app không thoát; Huỷ → giữ cửa sổ.
- [ ] macOS 14: ⌥⌘7 → toast "Quay màn hình cần macOS 15 trở lên".
- [ ] Menu thanh trạng thái → Chụp màn hình → "Quay màn hình (⌥⌘7)" mở thanh chuẩn bị như phím tắt. macOS 14: Cài đặt không có tab "Quay màn hình", tab Quyền không có Micro/Camera.
- [ ] Còn cửa sổ xem lại chưa lưu (hoặc đang quay / đang lưu dở) → "Thoát Keeper" → hỏi "Còn video chưa lưu"; Huỷ → app chạy tiếp; Thoát → app thoát, thư mục lưu không còn file ẩn `.ClipKeeper…`, `~/Library/Caches/ClipKeeper/Recordings` không còn bản thô.
- [ ] Quay toàn màn hình 5K (hoặc vùng rộng > 4096 px) → lưu MP4 → video giữ nguyên độ phân giải (HEVC).
- [ ] Để OhMyShot (hoặc app khác giữ ⌥⌘1…5) chạy → mở Keeper: phím nào hoạt động thì đúng một app phản hồi (không chụp đôi); Cài đặt → Phím tắt → "Khôi phục mặc định" báo "… đang bị app khác giữ" cho các phím trùng; đổi sang tổ hợp khác → hoạt động.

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
