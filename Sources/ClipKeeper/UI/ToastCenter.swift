import AppKit
import SwiftUI

/// Thông báo nhỏ ở cạnh dưới màn hình, tự ẩn sau vài giây.
@MainActor
final class ToastCenter {
    static let shared = ToastCenter()
    private static let duration: Duration = .seconds(2.5)

    private var panel: KeyablePanel?
    private var hideTask: Task<Void, Never>?

    func show(_ message: String, symbol: String = "info.circle.fill", actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let view = ToastView(message: message, symbol: symbol, actionTitle: actionTitle) { [weak self] in
            action?()
            self?.hide()
        }
        let hosting = NSHostingView(rootView: view)
        panel.contentView = hosting
        let size = hosting.fittingSize
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY + 80, width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.duration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true
        )
        // Trên lớp phủ chụp/quay (`.screenSaver`) và thanh chuẩn bị quay: toast báo lỗi quyền lúc lớp phủ đang mở vẫn thấy được.
        panel.level = NSWindow.Level(rawValue: RecordingSetupBar.level.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        return panel
    }
}

private struct ToastView: View {
    let message: String
    let symbol: String
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.accent)
            Text(message)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380, alignment: .leading)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .controlSize(.small)
                    .tint(Theme.accent)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(VisualEffectBackground(material: .hudWindow))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .padding(10)
    }
}
