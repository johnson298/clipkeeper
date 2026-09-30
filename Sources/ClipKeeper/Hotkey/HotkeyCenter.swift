import Carbon.HIToolbox
import ClipKeeperCore
import os

/// Đăng ký phím tắt toàn cục bằng Carbon `RegisterEventHotKey` (không cần quyền Accessibility).
@MainActor
final class HotkeyCenter {
    private static let signature: OSType = 0x434B_4850 // "CKHP"
    private let logger = Logger(subsystem: "com.clipkeeper", category: "hotkey")

    private var refs: [HotkeyAction: EventHotKeyRef] = [:]
    private var handlers: [HotkeyAction: () -> Void] = [:]
    private var eventHandler: EventHandlerRef?

    init() {
        installEventHandler()
    }

    /// Đăng ký (hoặc đăng ký lại) phím cho một hành động. Trả về false nếu tổ hợp đã bị app khác giữ.
    @discardableResult
    func register(_ action: HotkeyAction, combo: HotkeyCombo, handler: @escaping () -> Void) -> Bool {
        unregister(action)
        handlers[action] = handler
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(HotkeyAction.allCases.firstIndex(of: action) ?? 0))
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode, combo.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr, let ref else {
            logger.error("Không đăng ký được phím \(combo.display, privacy: .public) (status \(status))")
            return false
        }
        refs[action] = ref
        return true
    }

    func unregister(_ action: HotkeyAction) {
        if let ref = refs.removeValue(forKey: action) {
            UnregisterEventHotKey(ref)
        }
    }

    /// Tạm tắt tất cả (khi đang ghi phím mới trong Settings).
    func suspend() {
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }

    private func fire(id: UInt32) {
        let actions = HotkeyAction.allCases
        guard Int(id) < actions.count else { return }
        handlers[actions[Int(id)]]?()
    }

    private func installEventHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            guard status == noErr else { return status }
            let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { center.fire(id: hotKeyID.id) }
            return noErr
        }, 1, &spec, context, &eventHandler)
    }
}
