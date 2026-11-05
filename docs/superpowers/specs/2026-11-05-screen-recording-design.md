# ClipKeeper — Quay màn hình

## Vì sao

Người dùng quay màn hình cho hai việc:

1. **Video bằng chứng gửi team** — gặp lỗi trên web/app, quay lại thật nhanh, sửa sơ rồi gửi.
2. **Video hướng dẫn đăng YouTube (vlog)** — quay dài, có tiếng thuyết minh qua mic, thỉnh thoảng bật camera
   quay mặt ở góc phải dưới.

Trước đây dùng Loom, OBS… Điểm khó chịu nhất: **không thu được tiếng máy** (OBS phải cài driver âm thanh ảo).
ClipKeeper thu tiếng máy bằng ScreenCaptureKit có sẵn trong macOS — không cài gì thêm. Đây là điểm ăn tiền.

## Mục tiêu

- Phím **⌥⌘7** (mặc định, đổi được): mở lớp phủ chuẩn bị quay. Bấm lại ⌥⌘7 khi đang quay = dừng.
- Chọn **vùng / cửa sổ / toàn màn hình**; bật/tắt **tiếng máy**, **mic**, **camera** trước khi quay.
- Đếm ngược 3 giây rồi quay. Trong lúc quay: HUD nổi có thời gian, **tạm dừng / tiếp tục**, **dừng**, **huỷ**.
- Dừng → mở **cửa sổ xem lại & sửa**: cắt đầu/đuôi, cắt đoạn giữa, tăng tốc từng đoạn, crop khung hình.
- Nút **Lưu** → xuất **MP4** (mặc định), **MOV** hoặc **GIF** vào thư mục mặc định (đổi được trong Cài đặt).

## Không làm (non-goals)

- Thêm chữ/mũi tên/hiệu ứng lên video, nhạc nền, phụ đề.
- Tự đăng YouTube / upload / tạo link chia sẻ.
- Quay vùng vắt qua nhiều màn hình (mỗi lần quay một màn hình).
- Video vào lịch sử clipboard của ClipKeeper.
- Hỗ trợ quay trên macOS 14 (xem Ràng buộc).

## Anti-goals (làm được nhưng vẫn là thất bại)

- Video không có tiếng máy khi người dùng đã bật "Tiếng máy".
- HUD, viền vùng quay, đếm ngược, thanh điều khiển của ClipKeeper lọt vào video
  (**ngoại trừ** khung camera — nó phải có trong video).
- Đóng cửa sổ xem lại là mất bản quay mà không hỏi.
- Tiếng mic và tiếng máy nằm ở hai track riêng trong file xuất (YouTube/QuickTime/Slack chỉ phát track đầu → mất tiếng).
  File xuất luôn có **một** track âm thanh đã trộn.
- Video bị mờ trên Retina (quay ở độ phân giải pixel gốc của màn hình).
- App nặng lên đáng kể: không nhúng thư viện ngoài (FFmpeg…), chỉ framework hệ thống.

## Ràng buộc

- Xây tiếp trong app hiện có: Swift Package, AppKit + SwiftUI, `build.sh`. App vẫn chạy trên macOS 14,
  nhưng **tính năng quay cần macOS 15+** (`SCStreamConfiguration.captureMicrophone` thu mic chung luồng với
  màn hình). Trên macOS 14: ⌥⌘7 hiện toast "Quay màn hình cần macOS 15 trở lên", không crash.
- Chỉ framework hệ thống: ScreenCaptureKit, AVFoundation, AVKit, CoreImage, ImageIO.
- Logic thuần nằm trong **ClipKeeperCore** có test (Swift Testing): mô hình chỉnh sửa (đoạn, cắt, tốc độ),
  ánh xạ thời gian, hình học crop, kế hoạch khung hình GIF, đặt tên file, vị trí khung camera/HUD.
  Phần AppKit/AVFoundation ở target app.
- Quyền: Ghi màn hình (đã có), **Micro** và **Camera** (thêm `NSMicrophoneUsageDescription`,
  `NSCameraUsageDescription` vào Info.plist; thêm dòng vào tab "Quyền" trong Cài đặt). Chỉ xin quyền khi
  người dùng bật mic/camera lần đầu. Bị từ chối → toast + nút mở System Settings, quay tiếp không có nguồn đó.
- Ghi chú và UI tiếng Việt như phần còn lại của app.

## Cách hoạt động

### 1. Chuẩn bị (⌥⌘7)

- Bấm ⌥⌘7 → lớp phủ chọn vùng trên mọi màn hình (như ⌥⌘5, ảnh đóng băng làm nền) +
  **thanh điều khiển** ở giữa cạnh trên màn hình có chuột:
  `[Vùng] [Cửa sổ] [Toàn màn hình]  |  [Tiếng máy] [Mic] [Camera]  |  [● Quay]  [✕]`
- **Vùng** (mặc định): kéo chọn vùng, chỉnh bằng tay nắm, bấm **Quay** hoặc ↩.
  Vùng giới hạn trong một màn hình (như ⌥⌘5).
- **Cửa sổ**: rê chuột → cửa sổ sáng lên (như ⌥⌘3), click → quay **khung của cửa sổ đó lúc bấm quay**
  (thực chất là quay vùng bằng đúng khung cửa sổ, trên màn hình chứa phần lớn cửa sổ). Không bám theo khi cửa sổ
  di chuyển/đổi cỡ; cửa sổ khác đè lên thì cũng vào video. Nhờ vậy khung camera và mọi thứ khác dùng chung đường
  quay vùng.
- **Toàn màn hình**: click vào màn hình muốn quay.
- Tiếng máy / Mic / Camera là nút bật-tắt, **nhớ theo lần trước**. Lần đầu: tiếng máy bật, mic tắt, camera tắt.
- Esc hoặc ✕: huỷ.

### 2. Đếm ngược và quay

- Số 3-2-1 lớn giữa vùng quay (không vào video), rồi bắt đầu ghi.
- Vùng quay có viền mỏng (ngoài vùng, không vào video) để biết đang quay chỗ nào.
- **HUD** nổi ngay dưới vùng quay (không đủ chỗ thì lên trên/vào trong — như HUD chụp cuộn):
  `● 00:42   [⏸ Tạm dừng] [■ Dừng] [✕ Huỷ]`. Không vào video.
- **Tạm dừng**: phần tạm dừng không có trong video (không có khoảng đen), đồng hồ dừng.
- **Dừng** (nút, hoặc ⌥⌘7) → mở cửa sổ xem lại. **Huỷ** → hỏi xác nhận nếu đã quay > 5 giây, rồi bỏ file.
- **Camera**: khung tròn ~180 pt, mặc định ở góc phải dưới **của vùng quay** (cách mép 24 pt), kéo được.
  Đây là cửa sổ thật trên màn hình nên tự có trong video (luồng quay loại trừ app mình **trừ** cửa sổ camera).
  Ảnh camera lật gương như FaceTime.
- Trong lúc quay, các phím chụp ảnh ⌥⌘1–6 bị bỏ qua.
- **Luồng quay tự dừng** (rút màn hình, máy ngủ, macOS "Dừng chia sẻ", lỗi ghi): chốt phần đã ghi được, mở cửa sổ
  xem lại như khi bấm Dừng + toast "Quay bị dừng: <lý do>". Chưa ghi được khung nào → chỉ toast lỗi.
- Mic/camera dùng **thiết bị mặc định của hệ thống** (không có bộ chọn thiết bị).
- Bật mic/camera mà bị từ chối quyền → nút đó tự tắt lại + toast có nút mở System Settings.

### 3. Ghi file

- Quay ở **pixel gốc** của màn hình (Retina 2×), **30 fps** mặc định (Cài đặt cho chọn 60 fps), H.264,
  không hiện con trỏ… *(quyết định: **có** hiện con trỏ — video hướng dẫn cần thấy chuột)*.
- Bản quay thô ghi vào thư mục tạm của app (`~/Library/Caches/ClipKeeper/Recordings/`), có thể nhiều track âm thanh.
- Tạm dừng thực hiện bằng cách bỏ các khung trong lúc dừng và dời mốc thời gian các khung sau — video liền mạch.

### 4. Xem lại & sửa

Cửa sổ thường (không phải panel nổi), tiêu đề "Xem lại video", kích thước vừa màn hình:

- **Khung xem** phát video *đã áp dụng* cắt/tốc độ (xem đúng thứ sẽ xuất). Space: phát/dừng.
- **Thanh thời gian** bên dưới: dải ảnh thu nhỏ, đầu phát kéo được, hai **tay nắm cắt** ở hai đầu.
- **Chia đoạn**: nút "Chia" (phím S) chia đoạn tại đầu phát. Click chọn một đoạn →
  **Xoá đoạn** (⌫) hoặc **Tốc độ** 1× / 1.5× / 2× / 4×. Đoạn bị xoá hiện gạch chéo, xuất ra sẽ bỏ.
  Đoạn tăng tốc giữ cao độ giọng (không bị "giọng chuột").
- **Crop**: nút "Crop" bật khung chọn trên hình (kéo tay nắm như vùng chọn ảnh); vùng ngoài tối đi.
  Nút "Bỏ crop" để về nguyên khung.
- **Hoàn tác** ⌘Z / ⇧⌘Z cho mọi thao tác sửa.
- Thanh dưới cùng: thời lượng sau khi sửa · định dạng **MP4 / MOV / GIF** (nhớ lần trước, mặc định MP4) ·
  **Lưu** (⌘S).
- **Lưu** → xuất (thanh tiến độ, huỷ được) → file vào thư mục lưu → toast "Đã lưu video" + nút **Mở thư mục**
  (Finder chọn sẵn file) → đóng cửa sổ, xoá bản thô.
- Đóng cửa sổ khi chưa lưu → hỏi "Bỏ video vừa quay?" (Bỏ / Huỷ). Bỏ → xoá bản thô.
- App thoát khi còn bản thô chưa lưu → lần mở app sau xoá các bản thô cũ hơn 24 giờ trong thư mục tạm
  *(quyết định: không khôi phục, chỉ dọn rác; chạy lúc khởi động nên không đụng cửa sổ nào đang mở)*.
- **Một** lần quay tại một thời điểm; cửa sổ xem lại thì mở được nhiều cái song song, mỗi cái giữ bản thô riêng và
  hỏi "Bỏ video?" riêng. Đang có cửa sổ xem lại vẫn bấm ⌥⌘7 quay tiếp được.

### 5. Xuất file

- **MP4 / MOV**: H.264, giữ độ phân giải sau crop, **một track âm thanh AAC đã trộn** mic + tiếng máy.
  Không có nguồn âm nào → không có track âm thanh.
- **GIF**: không có tiếng; 12 fps; cạnh dài tối đa 960 px (thu nhỏ giữ tỉ lệ); lặp vô hạn.
- Tên file: `ClipKeeper 2026-11-05 at 10.30.12.mp4` — cùng kiểu với ảnh chụp: mở rộng `ScreenshotFileNamer`
  nhận phần mở rộng (`png`/`mp4`/`mov`/`gif`), trùng tên thêm " (2)".
- Thư mục lưu mặc định `~/Movies/ClipKeeper`, đổi trong Cài đặt; tự tạo nếu chưa có.

### 6. Cài đặt

Tab mới **"Quay màn hình"** (sau "Chụp màn hình"): thư mục lưu (Chọn… / Mở), định dạng mặc định,
khung hình 30/60 fps. Tab "Phím tắt" tự có dòng ⌥⌘7 (thêm `HotkeyAction`). Tab "Quyền" thêm Micro, Camera.

## Quyết định của Claude (người dùng giao "cứ làm theo ý bạn" — kiểm tra khi đọc)

1. Thanh điều khiển chọn chế độ Vùng / Cửa sổ / Toàn màn hình kiểu ⇧⌘5 của macOS, thay vì phím tắt riêng từng chế độ.
2. Chia đoạn rồi xoá/tăng tốc từng đoạn — gộp "cắt đoạn giữa" và "tăng tốc" vào một thao tác.
3. Xem lại phát bản đã áp dụng cắt/tốc độ; crop chỉ hiện bằng khung tối, áp khi xuất.
4. Khung camera là cửa sổ thật (thấy mình khi quay, kéo được), hình tròn, lật gương.
5. Hiện con trỏ chuột trong video; 30 fps mặc định; H.264 (tương thích Slack/Jira/YouTube hơn HEVC).
6. Trong lúc quay bỏ qua ⌥⌘1–6; không đưa video vào lịch sử clipboard.
7. Quay chỉ trên macOS 15+, app vẫn chạy trên 14.
8. Không khôi phục bản quay khi app bị thoát giữa chừng; chỉ dọn bản thô cũ.
9. Chế độ Cửa sổ = quay vùng bằng khung cửa sổ lúc bấm quay (không bám theo cửa sổ) — đơn giản, camera vẫn hiện.
10. Luồng quay tự dừng → giữ phần đã ghi, mở xem lại; mic/camera dùng thiết bị mặc định.

## Để người làm tự quyết

- Bố cục chi tiết, màu, icon của thanh điều khiển, HUD, cửa sổ sửa (theo phong cách hiện có của app).
- Chọn `AVAssetWriter` + `SCStreamOutput` hay `SCRecordingOutput` — miễn tạm dừng liền mạch được.
- Cách trộn hai nguồn âm (khi xuất qua `AVAssetExportSession` từ composition, hay tự trộn).
- Bitrate ghi thô; preset xuất.
