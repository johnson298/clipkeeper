import AppKit
import Carbon.HIToolbox
import ClipKeeperCore
import SwiftUI

/// Trạng thái HUD khi đang quay; coordinator cập nhật `elapsed`/`isPaused` mỗi 0.5 giây.
@MainActor
@Observable
final class RecordingHUDModel {
    var elapsed: TimeInterval = 0
    var isPaused = false
    /// Có khung camera: hiện nút camera ▾. Đặt trước `showRecording` (kích thước HUD đo lúc mở).
    var hasCamera = false
    var isCameraHidden = false
    /// Camera đang dùng (`uniqueID`) — dấu ✓ trong menu.
    var cameraID: String?
    @ObservationIgnored var onPauseToggle: () -> Void = {}
    @ObservationIgnored var onToggleCameraHidden: () -> Void = {}
    @ObservationIgnored var onSelectCamera: (String) -> Void = { _ in }
    @ObservationIgnored var onStop: () -> Void = {}
    @ObservationIgnored var onCancel: () -> Void = {}

    /// mm:ss, hoặc hh:mm:ss khi quá một giờ.
    static func format(_ elapsed: TimeInterval) -> String {
        let total = max(0, Int(elapsed))
        let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}

private struct RecordingHUDView: View {
    let model: RecordingHUDModel
    var body: some View {
        HStack(spacing: 10) {
            pulsingDot
            Text(RecordingHUDModel.format(model.elapsed))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
            // Luôn giữ chỗ cho nhãn: panel HUD có kích thước cố định (đo lúc chưa dừng), nếu nhãn chen vào thì
            // nội dung tràn panel và nút tạm dừng dịch sang phải ~40 pt — cú bấm "Tiếp tục" trượt nút.
            Text("Tạm dừng")
                .foregroundStyle(.yellow)
                .opacity(model.isPaused ? 1 : 0)
                .accessibilityHidden(!model.isPaused)
            Button { model.onPauseToggle() } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .frame(width: 14)
            }
            .buttonStyle(.plain)
            .help(model.isPaused ? "Tiếp tục" : "Tạm dừng")
            if model.hasCamera {
                Button { showCameraMenu() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.isCameraHidden ? "video.slash.fill" : "video.fill")
                            .frame(width: 18)
                        Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.75)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Đổi camera hoặc ẩn / hiện khung camera")
            }
            Button("■ Dừng") { model.onStop() }
                .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.small)
            Button { model.onCancel() } label: { Label("Huỷ", systemImage: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(VisualEffectBackground(material: .hudWindow))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private extension RecordingHUDView {
    /// Menu dựng lúc bấm: luôn đúng camera đang cắm.
    func showCameraMenu() {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: model.isCameraHidden ? "Hiện camera" : "Ẩn camera") {
            model.onToggleCameraHidden()
        })
        menu.addItem(.separator())
        let cameras = MediaDevices.cameras()
        if cameras.isEmpty { menu.addDisabledItem("Không tìm thấy camera") }
        for device in cameras {
            menu.addItem(ClosureMenuItem(title: device.name, isOn: device.id == model.cameraID) {
                model.onSelectCamera(device.id)
            })
        }
        menu.popUpAtCurrentEvent()
    }

    /// Chấm đỏ nhấp nháy theo thời gian khi đang quay; đứng yên màu vàng khi tạm dừng (không giữ trạng thái nên tiếp tục là chạy lại ngay).
    var pulsingDot: some View {
        TimelineView(.animation(paused: model.isPaused)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.6
            Circle()
                .fill(model.isPaused ? Color.yellow : Color.red)
                .frame(width: 9, height: 9)
                .opacity(model.isPaused ? 1 : 0.625 + 0.375 * cos(phase))
        }
    }
}

private struct RecordingBorderView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2).strokeBorder(Color.red, lineWidth: 2).padding(1)
    }
}

private struct CountdownView: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(.system(size: 96, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .frame(width: 160, height: 160)
            .background(Circle().fill(.black.opacity(0.55)))
    }
}

/// Đếm ngược 3-2-1, viền quanh vùng quay và HUD. Mọi panel là cửa sổ của app mình nên recorder tự loại khỏi video.
@MainActor
final class RecordingChrome {
    private static let borderOutset: CGFloat = 4
    private static let countdownFrom = 3
    private static let escapeKeyCode = UInt32(kVK_Escape)

    private let screen: NSScreen
    private let region: CGRect
    private var borderPanel: NSPanel?
    private var hudPanel: KeyablePanel?
    private var countdownPanel: KeyablePanel?
    private let hotkeys: HotkeyCenter
    private var escapeToken: UInt32?
    private var isCancelled = false
    /// Tăng mỗi lần bắt đầu/đóng: lần đếm cũ nhận ra mình đã bị thay thế và thoát mà không phá lần mới.
    private var generation = 0

    /// `region`: toạ độ Cocoa toàn cục.
    init(screen: NSScreen, region: CGRect, hotkeys: HotkeyCenter) {
        self.hotkeys = hotkeys
        self.screen = screen
        self.region = region
    }

    /// Hiện 3-2-1 giữa vùng. `false` = bị huỷ (Esc hoặc task bị huỷ); `onCancel` chỉ gọi khi người dùng bấm Esc.
    func countdown(onCancel: @escaping () -> Void) async -> Bool {
        endCountdown() // lần đếm trước (nếu còn) phải kết thúc hẳn, không rò đăng ký phím
        isCancelled = false
        generation += 1
        let mine = generation
        let hosting = NSHostingView(rootView: CountdownView(number: Self.countdownFrom))
        let size = hosting.fittingSize
        let frame = CGRect(
            x: region.midX - size.width / 2, y: region.midY - size.height / 2, width: size.width, height: size.height)
        let panel = makePanel(frame: frame, hasShadow: false)
        panel.ignoresMouseEvents = true
        panel.contentView = hosting
        // Esc là phím tắt Carbon tạm: hoạt động dù app không active, và bị nuốt (app bên dưới không nhận).
        escapeToken = hotkeys.registerTemporary(keyCode: Self.escapeKeyCode) { [weak self] in
            guard let self, !self.isCancelled else { return }
            self.isCancelled = true
            onCancel()
        }
        panel.orderFrontRegardless()
        countdownPanel = panel
        defer { if generation == mine { endCountdown() } }

        for number in stride(from: Self.countdownFrom, through: 1, by: -1) {
            hosting.rootView = CountdownView(number: number)
            try? await Task.sleep(for: .seconds(1))
            if isCancelled || Task.isCancelled || generation != mine { return false }
        }
        return true
    }

    /// Viền ngoài vùng + HUD ngay dưới (hoặc trên) vùng.
    func showRecording(model: RecordingHUDModel) {
        let outset = region.insetBy(dx: -Self.borderOutset, dy: -Self.borderOutset)
        let border = makePanel(frame: outset, hasShadow: false)
        border.ignoresMouseEvents = true
        border.contentView = NSHostingView(rootView: RecordingBorderView())
        border.orderFrontRegardless()
        borderPanel = border

        let hosting = NSHostingView(rootView: RecordingHUDView(model: model))
        let frame = ScrollHUDPlacement.frame(
            selection: outset, size: hosting.fittingSize, visible: screen.visibleFrame)
        let hud = makePanel(frame: frame, hasShadow: true)
        hud.contentView = hosting
        hud.orderFrontRegardless()
        hudPanel = hud
    }

    func close() {
        generation += 1
        endCountdown()
        for panel in [borderPanel, hudPanel] {
            panel?.orderOut(nil)
            panel?.contentView = nil
        }
        borderPanel = nil
        hudPanel = nil
    }

    private func endCountdown() {
        if let escapeToken { hotkeys.unregisterTemporary(escapeToken) }
        escapeToken = nil
        countdownPanel?.orderOut(nil)
        countdownPanel?.contentView = nil
        countdownPanel = nil
    }

    private func makePanel(frame: CGRect, hasShadow: Bool) -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.setFrame(frame, display: false)
        panel.animationBehavior = .none
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = hasShadow
        panel.isReleasedWhenClosed = false
        return panel
    }
}
