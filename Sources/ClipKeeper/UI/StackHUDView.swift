import AppKit
import ClipKeeperCore
import SwiftUI

/// HUD góc phải-dưới khi Paste Stack đang bật.
@MainActor
final class StackHUDController {
    private var panel: KeyablePanel?

    func show(items: [ClipItem], next: ClipItem?, order: PasteStack<ClipItem>.Order, listening: Bool) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let hosting = NSHostingView(rootView: StackHUDView(items: items, next: next, order: order, listening: listening))
        panel.contentView = hosting
        let size = hosting.fittingSize
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let frame = screen?.visibleFrame {
            panel.setFrame(
                NSRect(x: frame.maxX - size.width - 16, y: frame.minY + 16, width: size.width, height: size.height),
                display: true
            )
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        return panel
    }
}

struct StackHUDView: View {
    static let visibleCount = 5

    let items: [ClipItem]
    let next: ClipItem?
    let order: PasteStack<ClipItem>.Order
    let listening: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .foregroundStyle(Theme.accent)
                Text("Paste Stack")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("\(items.count) mục")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Theme.accent.opacity(0.18)))
                Spacer(minLength: 8)
                Text(order == .fifo ? "Cũ → mới" : "Mới → cũ")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            if items.isEmpty {
                Text("Copy vài thứ, rồi ⌘V để dán lần lượt.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(orderedItems.prefix(Self.visibleCount), id: \.id) { item in
                        let isNext = item.id == next?.id
                        HStack(spacing: 6) {
                            Image(systemName: isNext ? "arrow.right.circle.fill" : Theme.symbol(for: item.kind))
                                .font(.system(size: 10))
                                .foregroundStyle(isNext ? Theme.accent : .secondary)
                                .frame(width: 12)
                            Text(item.displayTitle.isEmpty ? "—" : item.displayTitle)
                                .font(.system(size: 11.5, weight: isNext ? .semibold : .regular))
                                .lineLimit(1)
                        }
                    }
                    if items.count > Self.visibleCount {
                        Text("+ \(items.count - Self.visibleCount) mục nữa")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Text(listening ? "⌘V dán mục kế tiếp · ⌃⇧⌘V để tắt" : "⌥⌘V dán mục kế tiếp · ⌃⇧⌘V để tắt")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 280, alignment: .leading)
        .background(VisualEffectBackground(material: .hudWindow))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1)
        )
        .padding(8)
    }

    /// Theo thứ tự sẽ được dán.
    private var orderedItems: [ClipItem] {
        order == .fifo ? items : items.reversed()
    }
}
