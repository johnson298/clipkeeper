import ClipKeeperCore
import SwiftUI

/// ⌘⇧E: sửa nội dung mục text/link.
struct ContentEditorView: View {
    @Bindable var model: PanelViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sửa nội dung", systemImage: "pencil")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
            TextEditor(text: $model.editText)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .focused($focused)
            HStack {
                Text("\(model.editText.count.formatted()) ký tự")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                if model.editingItem?.kind == .richText {
                    Text("· Lưu thay đổi sẽ bỏ định dạng gốc")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("Huỷ") { model.closeOverlay() }
                Button("Lưu  ⌘↩") { model.saveEdit() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
        .padding(18)
        .frame(width: 560, height: 340)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { focused = true }
    }
}
