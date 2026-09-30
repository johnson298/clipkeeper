import AppKit
import ClipKeeperCore
import SwiftUI

/// Nút ghi phím tắt: bấm vào rồi nhấn tổ hợp mới (Esc để huỷ).
struct HotkeyRecorder: View {
    let combo: HotkeyCombo
    let onRecord: (HotkeyCombo) -> Void
    let onBegin: () -> Void
    let onCancel: () -> Void

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Button(action: toggle) {
                Text(isRecording ? "Nhấn tổ hợp phím…" : combo.display)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(minWidth: 130)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? Theme.accent : nil)
            if let hint {
                Text(hint).font(.system(size: 10.5)).foregroundStyle(.red)
            }
        }
        // Rời tab / đóng cửa sổ khi đang ghi → huỷ để đăng ký lại phím tắt.
        .onDisappear { if isRecording { cancel() } }
        .onReceive(NotificationCenter.default.publisher(for: .settingsWillClose)) { _ in
            if isRecording { cancel() }
        }
    }

    private func toggle() {
        isRecording ? cancel() : start()
    }

    private func start() {
        hint = nil
        isRecording = true
        onBegin()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Chỉ nuốt phím gõ trong cửa sổ Settings; phím ở panel lịch sử đi qua bình thường.
            guard event.window?.identifier == .settingsWindow else { return event }
            handle(event)
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == 53 { // Esc
            cancel()
            return
        }
        let combo = HotkeyCombo(
            keyCode: UInt32(event.keyCode),
            modifiers: Self.modifiers(from: event.modifierFlags),
            key: Self.keyName(for: event)
        )
        guard combo.isValid else {
            hint = "Cần có ⌘, ⌃ hoặc ⌥"
            return
        }
        stop()
        onRecord(combo)
    }

    private func cancel() {
        stop()
        onCancel()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
    }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> HotkeyCombo.Modifiers {
        var result: HotkeyCombo.Modifiers = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }

    private static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    static func keyName(for event: NSEvent) -> String {
        if let special = specialKeys[event.keyCode] { return special }
        let chars = event.charactersIgnoringModifiers?.uppercased() ?? ""
        return chars.isEmpty ? "#\(event.keyCode)" : chars
    }
}
