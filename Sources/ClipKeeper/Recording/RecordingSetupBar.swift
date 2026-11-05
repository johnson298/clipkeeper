import AppKit
import ClipKeeperCore
import SwiftUI

/// Cách chọn vùng quay ở bước chuẩn bị (⌥⌘7).
enum RecordingSetupMode: CaseIterable {
    case region, window, screen

    var title: String {
        switch self {
        case .region: "Vùng"
        case .window: "Cửa sổ"
        case .screen: "Toàn màn hình"
        }
    }

    var symbol: String {
        switch self {
        case .region: "rectangle.dashed"
        case .window: "macwindow"
        case .screen: "display"
        }
    }

    var help: String {
        switch self {
        case .region: "Kéo chọn vùng, chỉnh bằng tay nắm, rồi bấm Quay hoặc ↩"
        case .window: "Click vào cửa sổ cần quay"
        case .screen: "Click vào màn hình cần quay"
        }
    }
}

extension RecordingAudioMode {
    var title: String {
        switch self {
        case .systemAndMicrophone: "Máy + Mic"
        case .system: "Tiếng máy"
        case .microphone: "Mic"
        case .none: "Không tiếng"
        }
    }

    var menuTitle: String {
        switch self {
        case .systemAndMicrophone: "Tiếng máy + Mic"
        case .system: "Chỉ tiếng máy"
        case .microphone: "Chỉ mic"
        case .none: "Không ghi tiếng"
        }
    }

    var symbol: String {
        switch self {
        case .systemAndMicrophone, .system: "speaker.wave.2.fill"
        case .microphone: "mic.fill"
        case .none: "speaker.slash"
        }
    }
}

/// Trạng thái thanh chuẩn bị quay. Coordinator đặt giá trị và gắn các callback `@ObservationIgnored` (weak self).
@MainActor
@Observable
final class RecordingSetupModel {
    var mode: RecordingSetupMode = .region
    var systemAudio: Bool
    var microphone: Bool
    var camera: Bool
    /// nil = micro mặc định của hệ thống.
    var microphoneID: String?
    /// nil = camera mặc định của hệ thống.
    var cameraID: String?

    @ObservationIgnored var onModeChange: (RecordingSetupMode) -> Void = { _ in }
    @ObservationIgnored var onSelectAudio: (RecordingAudioMode) -> Void = { _ in }
    /// nil = micro mặc định.
    @ObservationIgnored var onSelectMicrophone: (String?) -> Void = { _ in }
    /// nil = tắt camera.
    @ObservationIgnored var onSelectCamera: (String?) -> Void = { _ in }
    /// true khi menu Âm thanh / Camera mở, false khi đóng — để nhả Esc/↩ tạm trong lúc chọn menu.
    @ObservationIgnored var onMenuTracking: (Bool) -> Void = { _ in }
    @ObservationIgnored var onRecord: () -> Void = {}
    @ObservationIgnored var onCancel: () -> Void = {}

    init(systemAudio: Bool, microphone: Bool, camera: Bool, microphoneID: String?, cameraID: String?) {
        self.systemAudio = systemAudio
        self.microphone = microphone
        self.camera = camera
        self.microphoneID = microphoneID
        self.cameraID = cameraID
    }

    var audioMode: RecordingAudioMode { RecordingAudioMode(systemAudio: systemAudio, microphone: microphone) }
}

/// Menu thả xuống của nút Âm thanh / Camera, dựng lúc bấm nên luôn đúng thiết bị đang cắm.
@MainActor
private enum SetupMenus {
    static func showAudio(model: RecordingSetupModel) {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: "Nguồn tiếng"))
        for mode in RecordingAudioMode.allCases {
            menu.addItem(ClosureMenuItem(title: mode.menuTitle, isOn: model.audioMode == mode) {
                model.onSelectAudio(mode)
            })
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Micro"))
        let defaultName = MediaDevices.defaultMicrophoneName.map { "Mặc định (\($0))" } ?? "Mặc định"
        menu.addItem(ClosureMenuItem(title: defaultName, isOn: model.microphoneID == nil) {
            model.onSelectMicrophone(nil)
        })
        for device in MediaDevices.microphones() {
            menu.addItem(ClosureMenuItem(title: device.name, isOn: model.microphoneID == device.id) {
                model.onSelectMicrophone(device.id)
            })
        }
        popUp(menu, model: model)
    }

    static func showCamera(model: RecordingSetupModel) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "Tắt camera", isOn: !model.camera) { model.onSelectCamera(nil) })
        menu.addItem(.separator())
        let cameras = MediaDevices.cameras()
        if cameras.isEmpty { menu.addDisabledItem("Không tìm thấy camera") }
        let selected = model.cameraID ?? MediaDevices.defaultCameraID
        for device in cameras {
            menu.addItem(ClosureMenuItem(title: device.name, isOn: model.camera && selected == device.id) {
                model.onSelectCamera(device.id)
            })
        }
        popUp(menu, model: model)
    }

    private static func popUp(_ menu: NSMenu, model: RecordingSetupModel) {
        model.onMenuTracking(true)
        menu.popUpAtCurrentEvent()
        model.onMenuTracking(false)
    }
}

/// `[Vùng] [Cửa sổ] [Toàn màn hình] | [Âm thanh ▾] [Camera ▾] | [● Quay] [✕]`
private struct RecordingSetupView: View {
    let model: RecordingSetupModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RecordingSetupMode.allCases, id: \.self) { mode in
                SetupButton(title: mode.title, symbol: mode.symbol, help: mode.help,
                            isOn: model.mode == mode) { model.onModeChange(mode) }
            }
            SetupDivider()
            SetupButton(title: model.audioMode.title, symbol: model.audioMode.symbol, help: "Chọn nguồn tiếng và micro",
                        isOn: model.audioMode != .none, showsMenu: true) { SetupMenus.showAudio(model: model) }
            SetupButton(title: "Camera", symbol: model.camera ? "video.fill" : "video.slash",
                        help: "Khung camera tròn trong video — kéo để đặt vị trí", isOn: model.camera,
                        showsMenu: true) { SetupMenus.showCamera(model: model) }
            SetupDivider()
            Button { model.onRecord() } label: {
                Label("Quay", systemImage: "record.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .focusEffectDisabled()
            .disabled(model.mode == .window)
            .help(model.mode == .window ? RecordingSetupMode.window.help : "Bắt đầu quay (↩)")
            .padding(.horizontal, 4)
            SetupButton(title: nil, symbol: "xmark", help: "Huỷ (Esc)", isOn: false) { model.onCancel() }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(VisualEffectBackground(material: .hudWindow, blendingMode: .withinWindow))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}

private struct SetupDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 5)
    }
}

/// Nút bật-tắt / chọn chế độ: tô màu nhấn khi bật, sáng nhẹ khi rê chuột.
private struct SetupButton: View {
    let title: String?
    let symbol: String
    let help: String
    let isOn: Bool
    /// Có menu thả xuống: thêm mũi tên ▾.
    var showsMenu = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                if let title { Text(title).font(.system(size: 12, weight: .medium)) }
                if showsMenu {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.75)
                }
            }
            .foregroundStyle(isOn ? Color.white : Color.white.opacity(0.82))
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 30, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .help(help)
    }

    private var fill: Color {
        if isOn { return Theme.accent }
        return isHovered ? Color.white.opacity(0.12) : .clear
    }
}

/// Panel chứa thanh chuẩn bị, giữa cạnh trên màn hình. Nằm trên lớp phủ chọn vùng / chọn cửa sổ (`.screenSaver`)
/// để vẫn bấm được khi lớp phủ đang mở; là cửa sổ của app mình nên không vào ảnh nền lẫn video.
@MainActor
final class RecordingSetupBar {
    static let level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)

    private var panel: KeyablePanel?

    func show(model: RecordingSetupModel, on screen: NSScreen) {
        close()
        let hosting = NSHostingView(rootView: RecordingSetupView(model: model))
        hosting.appearance = NSAppearance(named: .darkAqua)
        let frame = RecordingRegion.setupBarFrame(size: hosting.fittingSize, visibleFrame: screen.visibleFrame)
        let panel = KeyablePanel(
            contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.setFrame(frame, display: false)
        panel.animationBehavior = .none
        panel.level = Self.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}
