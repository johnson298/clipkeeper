import ClipKeeperCore
import SwiftUI

struct ClipRowView: View {
    let item: ClipItem
    let index: Int
    let isSelected: Bool
    /// Được chọn thêm để gộp (⇧↑↓ / ⌘-click).
    var isMarked = false
    let imageURL: URL?
    var onTogglePin: () -> Void = {}

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle.isEmpty ? " " : item.displayTitle)
                    .font(.system(size: 13, weight: item.isPinned && item.title != nil ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            // Luôn giữ chỗ để dòng không bị xô khi rê chuột.
            pinButton
                .opacity(item.isPinned || isHovered ? 1 : 0)
                .allowsHitTesting(item.isPinned || isHovered)
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.tertiary))
            }
        }
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(rowFill)
        )
        .overlay(alignment: .leading) {
            if isMarked {
                Capsule().fill(Theme.accent).frame(width: 3).padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    /// Hiện khi rê chuột (chưa ghim) hoặc luôn hiện (đã ghim); bấm để ghim/bỏ ghim.
    private var pinButton: some View {
        Button(action: onTogglePin) {
            Image(systemName: item.isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11))
                .foregroundStyle(pinTint)
                .frame(width: 20, height: 20)
                .background(
                    Circle().fill(isHovered ? Color.primary.opacity(isSelected ? 0 : 0.08) : .clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(item.isPinned ? "Bỏ ghim (⌘P)" : "Ghim (⌘P)")
    }

    private var pinTint: AnyShapeStyle {
        if isSelected { return AnyShapeStyle(.white) }
        return item.isPinned ? AnyShapeStyle(Theme.pin) : AnyShapeStyle(.secondary)
    }

    private var rowFill: AnyShapeStyle {
        if isSelected { return AnyShapeStyle(Theme.accent.gradient) }
        if isMarked { return AnyShapeStyle(Theme.accent.opacity(0.16)) }
        return AnyShapeStyle(Color.clear)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let folder = item.folder, item.isPinned { parts.append(folder) }
        if let app = item.sourceAppName { parts.append(app) }
        parts.append(Theme.relativeTime(item.lastUsedAt))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var badge: some View {
        if item.kind == .image, let url = imageURL, let image = ThumbnailCache.shared.image(at: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                )
        } else {
            let tint = Theme.color(for: item.kind)
            Image(systemName: Theme.symbol(for: item.kind))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? .white : tint)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(tint.opacity(0.14)))
                )
        }
    }
}
