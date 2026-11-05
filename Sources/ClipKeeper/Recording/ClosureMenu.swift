import AppKit

/// Mục menu gọi closure; dấu ✓ khi `isOn`.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, isOn: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = isOn ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func fire() { handler() }
}

@MainActor
extension NSMenu {
    /// Mục mờ, không bấm được (vd. "Không tìm thấy camera").
    func addDisabledItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    /// Mở tại chỗ chuột vừa bấm (sự kiện hiện tại) — dùng cho nút trong panel không kích hoạt app.
    /// Chạy đồng bộ tới khi menu đóng; mục được chọn đã chạy xong khi hàm trả về.
    func popUpAtCurrentEvent() {
        guard let event = NSApp.currentEvent, let view = event.window?.contentView else { return }
        autoenablesItems = false
        popUp(positioning: nil, at: view.convert(event.locationInWindow, from: nil), in: view)
    }
}
