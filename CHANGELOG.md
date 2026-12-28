# Changelog

Các thay đổi đáng chú ý của Keeper. Định dạng theo [Keep a Changelog](https://keepachangelog.com/vi/1.1.0/),
phiên bản theo [Semantic Versioning](https://semver.org/lang/vi/).

## [1.1.1] — 2026-12-28

### Sửa

- Bản tải về được ký bằng Developer ID và Apple notarize, nên macOS không còn chặn với cảnh báo
  "Apple could not verify…" ở lần mở đầu.

### Lưu ý khi cập nhật

- Chữ ký app thay đổi, nên có thể phải cấp lại các quyền (Accessibility, quay màn hình, mic, camera) một lần.
  Lịch sử và cài đặt giữ nguyên.

## [1.1.0] — 2026-12-03

### Thêm

- **Đổi tên thành Keeper**, icon mới. Bundle ID và thư mục dữ liệu giữ nguyên nên quyền và lịch sử không mất.
- **Chụp màn hình** (⌥⌘1…6): toàn màn hình, vùng + vẽ tại chỗ (9 công cụ, hoàn tác/làm lại), cửa sổ, OCR
  tiếng Việt/Anh offline, vùng nhanh, chụp cuộn trang. Ghim ảnh nổi, ghép ảnh từ lịch sử, watermark chữ/logo,
  tab Cài đặt → Chụp màn hình.
- **Quay màn hình** (⌥⌘7, macOS 15+): vùng / cửa sổ / toàn màn hình, tiếng máy, mic, khung camera, tạm dừng.
  Cửa sổ xem lại để cắt, chia đoạn, xoá, tua nhanh, crop; xuất MP4 / MOV / GIF. Chọn nguồn âm thanh, mic và
  camera trước và trong khi quay.
- Nút 📌 ghim trên từng dòng; ⌘N thêm mục ghim gõ tay.
- Cài đặt chia thành các tab trên thanh công cụ.
- Bộ cài **DMG** kéo-thả; bản phát hành là binary universal (Apple Silicon + Intel).

### Sửa

- Ảnh chụp và chữ OCR được đưa vào Paste Stack như một lần copy thường.
- Video lớn hơn giới hạn H.264 tự xuất HEVC, giữ nguyên độ phân giải.
- Hỏi trước khi thoát nếu còn video chưa lưu hoặc đang quay; không bao giờ ghi đè file đã có.
- Trả focus về app trước đó sau khi in ảnh chụp.

### Hiệu năng

- Chụp mọi màn hình song song trước khi hiện lớp phủ; mã hoá và lưu ảnh ngoài main thread.

## [1.0.0] — 2026-10-09

Bản đầu tiên: lịch sử clipboard có tìm kiếm không dấu, paste thẳng, ghim & thư mục, biến đổi văn bản,
Paste Stack, Split Copy, gộp mục, sửa nội dung, tab "App này", bỏ qua nội dung mật.

[1.1.1]: https://github.com/johnson298/clipkeeper/releases/tag/v1.1.1
[1.1.0]: https://github.com/johnson298/clipkeeper/releases/tag/v1.1.0
[1.0.0]: https://github.com/johnson298/clipkeeper/releases/tag/v1.0.0
