import ClipKeeperCore
import SwiftUI

/// ⌘M: chọn ký tự nối để gộp các mục đã chọn rồi dán.
struct MergeMenu: View {
    @Bindable var model: PanelViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(model.isImageMerge ? "Ghép \(model.markedItems.count) ảnh" : "Gộp \(model.markedItems.count) mục",
                  systemImage: "rectangle.stack.badge.plus")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(12)
            Divider()
            VStack(spacing: 1) {
                if model.isImageMerge {
                    ForEach(Array(CombineLayout.allCases.enumerated()), id: \.element) { index, layout in
                        layoutRow(layout, selected: index == model.mergeIndex)
                            .onTapGesture { model.apply(layout) }
                    }
                } else {
                    ForEach(Array(MergeSeparator.allCases.enumerated()), id: \.element) { index, separator in
                        row(separator, selected: index == model.mergeIndex)
                            .onTapGesture { model.apply(separator) }
                    }
                }
            }
            .padding(6)
            Text(model.isImageMerge ? "↑↓ chọn · ↩ ghép và dán · esc huỷ" : "↑↓ chọn · ↩ gộp và dán · esc huỷ")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
        .frame(width: 380)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func row(_ separator: MergeSeparator, selected: Bool) -> some View {
        optionRow(title: separator.title, subtitle: preview(separator), selected: selected)
    }

    private func layoutRow(_ layout: CombineLayout, selected: Bool) -> some View {
        optionRow(title: layout.title, subtitle: Self.subtitle(layout), selected: selected)
    }

    private static func subtitle(_ layout: CombineLayout) -> String {
        switch layout {
        case .horizontal: "Cạnh nhau"
        case .vertical: "Chồng lên nhau"
        case .grid: "Dạng lưới"
        }
    }

    private func optionRow(title: String, subtitle: String, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13, weight: .medium))
            Text(subtitle)
                .font(.system(size: 11))
                .lineLimit(1)
                .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
        }
        .foregroundStyle(selected ? .white : .primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.clear))
        )
        .contentShape(Rectangle())
    }

    private func preview(_ separator: MergeSeparator) -> String {
        let parts = model.markedItems
            .filter { $0.kind != .image && $0.kind != .file }
            .map { String($0.plainText.prefix(40)) }
        return separator.join(parts)
            .replacingOccurrences(of: "\n", with: " ⏎ ")
            .replacingOccurrences(of: "\t", with: " ⇥ ")
    }
}
