import AppKit
import ClipKeeperCore
import SwiftUI

/// Trạng thái HUD khi đang quay; coordinator cập nhật `elapsed`/`isPaused` mỗi 0.5 giây.
@MainActor
@Observable
final class RecordingHUDModel {
    var elapsed: TimeInterval = 0
    var isPaused = false
    @ObservationIgnored var onPauseToggle: () -> Void = {}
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
    @State private var isDotDimmed = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.isPaused ? Color.yellow : Color.red)
                .frame(width: 9, height: 9)
                .opacity(!model.isPaused && isDotDimmed ? 0.25 : 1)
                .animation(
                    model.isPaused ? .default : .easeInOut(duration: 0.8).repeatForever(autoreverses: true),
                    value: isDotDimmed)
            Text(RecordingHUDModel.format(model.elapsed))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
            if model.isPaused {
                Text("Tạm dừng").foregroundStyle(.yellow)
            }
            Button { model.onPauseToggle() } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.plain)
            .help(model.isPaused ? "Tiếp tục" : "Tạm dừng")
            Button("■ Dừng") { model.onStop() }
                .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.small)
            Button { model.onCancel() } label: { Label("Huỷ", systemImage: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(VisualEffectBackground(material: .hudWindow))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { isDotDimmed = true }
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
    private static let escapeKeyCode: UInt16 = 53

    private let screen: NSScreen
    private let region: CGRect
    private var borderPanel: NSPanel?
    private var hudPanel: KeyablePanel?
    private var countdownPanel: KeyablePanel?
    private var keyMonitor: Any?
    private var isCancelled = false

    /// `region`: toạ độ Cocoa toàn cục.
    init(screen: NSScreen, region: CGRect) {
        self.screen = screen
        self.region = region
    }

    /// Hiện 3-2-1 giữa vùng. `false` = bị huỷ (Esc hoặc task bị huỷ); `onCancel` chỉ gọi khi người dùng bấm Esc.
    func countdown(onCancel: @escaping () -> Void) async -> Bool {
        isCancelled = false
        let hosting = NSHostingView(rootView: CountdownView(number: Self.countdownFrom))
        let size = hosting.fittingSize
        let frame = CGRect(
            x: region.midX - size.width / 2, y: region.midY - size.height / 2, width: size.width, height: size.height)
        let panel = makePanel(frame: frame, hasShadow: false)
        panel.contentView = hosting
        // Panel là key nên nhận Esc dù app không active; monitor local bắt phím đó.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == Self.escapeKeyCode else { return event }
            MainActor.assumeIsolated {
                guard let self, !self.isCancelled else { return }
                self.isCancelled = true
                onCancel()
            }
            return nil
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        countdownPanel = panel
        defer { endCountdown() }

        for number in stride(from: Self.countdownFrom, through: 1, by: -1) {
            hosting.rootView = CountdownView(number: number)
            try? await Task.sleep(for: .seconds(1))
            if isCancelled || Task.isCancelled { return false }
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
        endCountdown()
        for panel in [borderPanel, hudPanel] {
            panel?.orderOut(nil)
            panel?.contentView = nil
        }
        borderPanel = nil
        hudPanel = nil
    }

    private func endCountdown() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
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
