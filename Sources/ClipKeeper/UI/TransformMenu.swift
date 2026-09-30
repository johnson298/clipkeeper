import ClipKeeperCore
import SwiftUI

/// Menu ⌘K: chọn phép biến đổi văn bản rồi paste.
struct TransformMenu: View {
    @Bindable var model: PanelViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .foregroundStyle(Theme.accent)
                TextField("Biến đổi văn bản…", text: $model.transformQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($focused)
                    .onSubmit { model.applySelectedTransform() }
            }
            .padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(Array(model.filteredTransforms.enumerated()), id: \.element) { index, transform in
                            row(transform, selected: index == model.transformIndex, preview: preview(transform))
                                .id(transform)
                                .onTapGesture { model.apply(transform) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: model.transformIndex) { _, index in
                    let list = model.filteredTransforms
                    guard list.indices.contains(index) else { return }
                    proxy.scrollTo(list[index])
                }
            }
            .frame(height: 300)
        }
        .frame(width: 420)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { focused = true }
    }

    private func preview(_ transform: TextTransform) -> String {
        guard let text = model.selectedItem?.plainText else { return "" }
        let sample = String(text.prefix(300))
        return transform.apply(sample).text
            .replacingOccurrences(of: "\n", with: " ⏎ ")
    }

    private func row(_ transform: TextTransform, selected: Bool, preview: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(transform.title)
                .font(.system(size: 13, weight: .medium))
            Text(preview)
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
}
