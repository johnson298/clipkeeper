import AppKit
import ClipKeeperCore
import Observation
import os

/// Chế độ Paste Stack: gom các mục copy liên tiếp, rồi mỗi lần ⌘V nạp mục kế tiếp vào clipboard.
@MainActor
@Observable
final class PasteStackController {
    static let advanceDelay: Duration = .milliseconds(150)
    /// Bỏ qua ⌘V do chính app gửi (paste từ panel) trong khoảng này.
    static let suppressWindow: TimeInterval = 0.6

    private(set) var isActive = false
    private(set) var stack = PasteStack<ClipItem>(order: .fifo)
    /// false khi không tạo được event tap → dùng phím dự phòng.
    private(set) var isListening = false

    @ObservationIgnored private let pasteService: PasteService
    @ObservationIgnored private let hud = StackHUDController()
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var suppressUntil = Date.distantPast
    @ObservationIgnored private let logger = Logger(subsystem: "com.clipkeeper", category: "stack")

    init(pasteService: PasteService) {
        self.pasteService = pasteService
    }

    func toggle(order: PasteStack<ClipItem>.Order) {
        isActive ? stop(message: "Đã tắt Paste Stack") : start(order: order)
    }

    func start(order: PasteStack<ClipItem>.Order) {
        stack = PasteStack(order: order)
        isActive = true
        isListening = installTap()
        refreshHUD()
        if !isListening {
            ToastCenter.shared.show(
                "Chưa có quyền Accessibility nên không theo dõi được ⌘V. Dùng phím “paste mục kế tiếp” (mặc định ⌥⌘V).",
                symbol: "exclamationmark.triangle.fill",
                actionTitle: "Cấp quyền"
            ) { PasteService.openAccessibilitySettings() }
        }
    }

    func stop(message: String? = nil) {
        removeTap()
        isActive = false
        stack.clear()
        hud.hide()
        if let message { ToastCenter.shared.show(message, symbol: "square.stack.3d.up.slash") }
    }

    /// Gọi khi có mục mới được lưu vào lịch sử.
    func didCapture(_ item: ClipItem) {
        guard isActive else { return }
        stack.push(item)
        loadPeekIntoPasteboard()
        refreshHUD()
    }

    /// Panel sắp gửi ⌘V của nó — không tính là paste từ stack.
    func suppressNextPaste() {
        suppressUntil = Date().addingTimeInterval(Self.suppressWindow)
    }

    /// Panel vừa ghi đè clipboard bằng mục khác → sau khi ⌘V của panel đã được xử lý, nạp lại mục kế tiếp của stack.
    func restoreAfterPanelPaste() {
        guard isActive else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.suppressWindow))
            guard let self, self.isActive else { return }
            self.loadPeekIntoPasteboard()
        }
    }

    /// Phím dự phòng: paste mục kế tiếp.
    func pasteNext() {
        guard isActive, stack.peek() != nil else { return }
        guard PasteService.isTrusted else {
            PasteService.openAccessibilitySettings()
            return
        }
        PasteService.sendCommandV()
        // Có tap thì tap sẽ tự advance khi thấy ⌘V vừa gửi.
        if !isListening { scheduleAdvance() }
    }

    // MARK: - Advance

    private func userPressedCommandV() {
        guard isActive, Date() > suppressUntil else { return }
        scheduleAdvance()
    }

    private func scheduleAdvance() {
        Task { [weak self] in
            try? await Task.sleep(for: Self.advanceDelay)
            self?.advance()
        }
    }

    private func advance() {
        guard isActive, stack.next() != nil else { return }
        if stack.isEmpty {
            stop(message: "Paste Stack đã hết mục")
        } else {
            loadPeekIntoPasteboard()
            refreshHUD()
        }
    }

    private func loadPeekIntoPasteboard() {
        guard let next = stack.peek() else { return }
        if let error = pasteService.write(next, mode: .original) {
            ToastCenter.shared.show(error, symbol: "exclamationmark.triangle.fill")
        }
    }

    private func refreshHUD() {
        hud.show(items: stack.items, next: stack.peek(), order: stack.order, listening: isListening)
    }

    // MARK: - Event tap (chỉ nghe, không chặn phím)

    private static let keyCodeV: Int64 = 9

    private func installTap() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<PasteStackController>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async { MainActor.assumeIsolated { controller.reenableTap() } }
                    return Unmanaged.passUnretained(event)
                }
                let flags = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
                if type == .keyDown,
                   event.getIntegerValueField(.keyboardEventKeycode) == PasteStackController.keyCodeV,
                   flags == .maskCommand,
                   event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    DispatchQueue.main.async { MainActor.assumeIsolated { controller.userPressedCommandV() } }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: context
        ) else {
            logger.error("Không tạo được event tap (thiếu quyền Accessibility?)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        return true
    }

    private func reenableTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
    }
}
