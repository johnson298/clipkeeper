# ClipKeeper — Chụp màn hình (Lightshot + OhMyShot)

## Vì sao

Người dùng đang dùng **OhMyShot** (⌥⌘1…5) và muốn thay cả nó lẫn Lightshot bằng ClipKeeper.
Điểm khó chịu của OhMyShot: muốn vẽ lên ảnh vừa chụp phải mở cửa sổ editor riêng.
Lightshot thì vẽ **ngay trên vùng vừa chọn**, xong copy là dán vào chat — đó là luồng dùng hằng ngày:

> chọn vùng → vẽ mũi tên → copy → dán vào chat.

Mục tiêu: luồng này nhanh nhất có thể (ít click, không cửa sổ phụ), mọi thứ chạy local, không mạng.

## Mục tiêu

| Phím (mặc định, đổi được) | Hành động |
|---|---|
| ⌥⌘1 | Chụp toàn màn hình (màn hình đang có con trỏ) → copy |
| ⌥⌘2 | **Chụp vùng + vẽ ngay tại chỗ (kiểu Lightshot)** → ⌘C/↩ copy & đóng |
| ⌥⌘3 | Chụp cửa sổ: rê chuột → cửa sổ sáng lên, click → copy |
| ⌥⌘4 | OCR: kéo vùng → copy chữ (Vision, offline, tiếng Việt + Anh) |
| ⌥⌘5 | Chụp vùng nhanh: thả chuột là copy, không thanh công cụ |
| ⌥⌘6 | Chụp cuộn trang (scrolling screenshot, tự ghép) *(phím: quyết định của Claude — OhMyShot không đặt sẵn)* |

Thêm:
- **Ghim ảnh nổi** (pin): nút trong thanh công cụ ⌥⌘2 → ảnh thành cửa sổ nổi luôn-trên-cùng.
- **Ghép nhiều ảnh**: trong panel lịch sử chọn ≥2 ảnh (⇧↑↓ / ⌘-click) → ⌘M → Ngang / Dọc / Lưới → ảnh ghép được lưu vào lịch sử và dán.
- **Watermark**: chữ và/hoặc ảnh logo, bật trong Cài đặt, áp lên ảnh xuất ra.
- Mọi ảnh/chữ copy ra đều tự vào lịch sử ClipKeeper (qua `ClipboardWatcher` như copy thường).

## Không làm (non-goals)

- Upload / chia sẻ / "tìm ảnh tương tự trên Google" (đều phải tải ảnh lên mạng) — người dùng loại.
- Làm đẹp ảnh (nền, gradient, bóng), dịch chữ, quay GIF — người dùng loại.
- Panel layers, template library, sửa/di chuyển nét vẽ sau khi vẽ, mũi tên cong, nét đứt — *quyết định của Claude*, để sau.

## Anti-goals (làm được nhưng vẫn là thất bại)

- Sau khi chụp ⌥⌘2 phải mở cửa sổ/editor khác mới vẽ được.
- Ảnh copy ra bị mờ trên màn hình Retina (phải giữ độ phân giải pixel gốc).
- Hiện tượng "giật": bấm phím xong > ~300 ms mới thấy lớp phủ chọn vùng.
- Thanh công cụ/viền/HUD của chính ClipKeeper lọt vào ảnh chụp.

## Ràng buộc

- Xây tiếp trong app hiện có: Swift Package, AppKit + SwiftUI, macOS 14+, `build.sh` đóng gói.
  Không thêm dependency ngoài (chỉ framework hệ thống: ScreenCaptureKit, Vision, CoreImage, CoreText).
- Logic thuần (hình học vùng chọn, mô hình nét vẽ + undo/redo, render nét vẽ, ghép ảnh cuộn, bố cục ghép ảnh,
  vị trí watermark, đặt tên file) nằm trong **ClipKeeperCore** và có test (Swift Testing). Phần AppKit ở target app.
- Phím tắt dùng hạ tầng sẵn có (`HotkeyAction` + Carbon `HotkeyCenter` + bộ ghi phím trong Cài đặt) —
  thêm case mới là tự có dòng trong tab Phím tắt, xung đột vẫn báo như cũ.
- Quyền **Screen Recording** (macOS hỏi lần đầu). Thêm mục vào tab "Quyền" trong Cài đặt như Accessibility.
  Không có quyền → toast hướng dẫn + nút mở System Settings, không crash.
- Ghi chú/UI tiếng Việt như phần còn lại của app.

## Cách hoạt động (đã thống nhất với người dùng)

### Lớp phủ chọn vùng (dùng chung cho ⌥⌘2, ⌥⌘4, ⌥⌘5, ⌥⌘6)
- Bấm phím → chụp **đóng băng** toàn bộ các màn hình (ScreenCaptureKit, loại trừ cửa sổ của ClipKeeper),
  hiện cửa sổ phủ không viền trên mỗi màn hình, nền là ảnh đóng băng tối đi.
- Kéo chuột để chọn vùng; vùng chọn hiện sáng; góc hiện kích thước (px). Kéo các tay nắm ở cạnh/góc để chỉnh.
- Esc huỷ bất cứ lúc nào.

### ⌥⌘2 — vẽ tại chỗ
- Thả chuột → thanh công cụ hiện cạnh vùng chọn (tự lật vào trong nếu sát mép màn hình):
  mũi tên · đường thẳng · khung chữ nhật · elip · bút · highlight · chữ · làm mờ (pixelate) · đánh số ①②③ ·
  màu · độ dày nét · undo/redo · (tách) copy · lưu · in · ghim · đóng.
- Phím: ⌘C hoặc ↩ copy & đóng · ⌘S lưu · ⌘P in · ⌘Z / ⇧⌘Z undo/redo · Esc huỷ.
- Ảnh xuất = vùng crop từ ảnh đóng băng + nét vẽ, ở độ phân giải pixel gốc, PNG.

### ⌥⌘5, ⌥⌘1, ⌥⌘3 — chụp nhanh
- Thả chuột / chụp xong là copy ngay, toast nhỏ "Đã copy ảnh".

### ⌥⌘4 — OCR
- Kéo vùng → nhận dạng chữ (VNRecognizeTextRequest, độ chính xác cao, `vi-VN` + `en-US`) → copy text.
- Không có chữ → toast "Không tìm thấy chữ".

## Quyết định của Claude (người dùng chưa xác nhận — kiểm tra khi đọc)

1. **Công cụ mặc định khi thanh công cụ hiện = công cụ dùng lần trước, lần đầu là mũi tên.**
   Luồng chính chỉ còn: kéo vùng → kéo mũi tên → ↩. Màu, độ dày cũng nhớ theo lần trước. Màu đầu: đỏ.
2. Khi đang có công cụ vẽ, **giữ Space + kéo** để di chuyển cả vùng chọn; kéo tay nắm để đổi kích thước.
   Đổi vùng sau khi đã vẽ: nét vẽ giữ nguyên vị trí trên màn hình (không bị co giãn theo).
3. Vùng chọn nằm trong **một** màn hình (màn hình bắt đầu kéo).
4. Lưu file: ⌘S lưu thẳng vào thư mục (mặc định `~/Pictures/ClipKeeper`, đổi được trong Cài đặt),
   tên `ClipKeeper 2026-10-28 at 14.03.22.png`; toast có nút "Mở thư mục". Không hỏi hộp thoại Save.
5. ⌥⌘1 chụp màn hình đang chứa con trỏ chuột.
6. ⌥⌘3 chụp cửa sổ không kèm bóng đổ; click vào màn nền (không trúng cửa sổ) = chụp cả màn hình đó.
7. Ghim ảnh nổi: kéo để di chuyển, cuộn chuột để phóng to/thu nhỏ, double-click hoặc Esc để đóng,
   chuột phải: Copy / Lưu / Đóng. Nhiều ảnh ghim cùng lúc được.
8. Ghép ảnh: nền trắng, khe 12 px, ảnh được co về cùng chiều cao (ngang) / cùng chiều rộng (dọc) / lưới gần vuông.
   Ghép xong lưu thành mục ảnh mới trong lịch sử và dán luôn (giống gộp text hiện có).
9. Watermark mặc định **tắt**. Cài đặt: chữ, ảnh logo (tuỳ chọn), vị trí (4 góc + giữa), độ mờ.
   Khi bật, áp cho **mọi** ảnh chụp copy/lưu ra (không áp cho ảnh ghép, không áp cho OCR).
10. Chụp cuộn: kéo chọn vùng → vùng có viền, chuột xuyên qua để người dùng **tự cuộn** app bên dưới
    (không tự động cuộn), HUD nhỏ "Đang chụp cuộn — ↩ Xong · Esc Huỷ". Chụp vùng ~6 lần/giây,
    ghép bằng so khớp hàng pixel (bỏ qua header/footer cố định). Không khớp (cuộn quá nhanh) → bỏ khung đó,
    HUD nhắc "Cuộn chậm lại". Giới hạn 20.000 px chiều cao. Xong → copy ảnh ghép.
10b. Chọn cuộn **tay** thay vì tự cuộn kiểu OhMyShot: không cần gửi sự kiện cuộn vào app khác, chạy được với mọi app
    (trình duyệt, Slack, PDF…), và người dùng kiểm soát được chỗ dừng. Nếu sau này muốn tự cuộn thì thêm chế độ riêng.
10c. Ảnh/chữ do ClipKeeper chụp được **ghi thẳng vào lịch sử** (`ClipStore.insert`, nguồn = "ClipKeeper"),
    không đi qua `CapturePolicy` — nên không bị rơi vì app bị chặn đang ở trước, hay vì vượt 20 MB (ảnh cuộn dài, ảnh ghép).
    Lần đổi clipboard tương ứng được đánh dấu bỏ qua (`ignoredChangeCount`) để watcher không xử lý lại.
    Ngoại lệ: khi người dùng **tạm dừng ghi** thì vẫn copy nhưng không lưu lịch sử (tôn trọng nút tạm dừng).
11. Menu thanh menu có thêm các mục chụp (kèm phím tắt) để dùng bằng chuột.
12. Âm thanh chụp: dùng âm "Grab"/"Tink" theo cài đặt âm thanh sẵn có (`playSound`).

## Để builder quyết

- Cấu trúc file/kiểu dữ liệu cụ thể, cách chia NSView/SwiftUI cho thanh công cụ (giữ gọn, theo phong cách app).
- Thuật toán so khớp hàng cho chụp cuộn (hash hàng + tìm offset lớn nhất khớp là đủ), ngưỡng chịu sai.
- Chi tiết vẽ mũi tên (đầu mũi tên tỉ lệ theo độ dày), cỡ chữ theo độ dày nét, mức pixelate.
- Bảng màu (khoảng 8 màu), các mức độ dày (3 mức).
