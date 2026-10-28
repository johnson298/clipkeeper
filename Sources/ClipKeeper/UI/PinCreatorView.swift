import ClipKeeperCore
import SwiftUI

/// ⌘N: tự gõ một mục ghim mới (số tài khoản, template…) không cần copy trước.
struct PinCreatorView: View {
    @Bindable var model: PanelViewModel
    @FocusState private var field: Field?

    private enum Field { case title, folder, content }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Thêm mục ghim", systemImage: "plus.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.pin)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Tên hiển thị").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Ví dụ: VCB – Nguyễn Văn A", text: $model.pinTitle)
                        .textFieldStyle(.roundedBorder)
                        .focused($field, equals: .title)
                        .onSubmit { field = .folder }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Thư mục").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Ví dụ: Ngân hàng", text: $model.pinFolder)
                        .textFieldStyle(.roundedBorder)
                        .focused($field, equals: .folder)
                        .onSubmit { field = .content }
                }
            }
            FolderChips(folders: model.folders, selection: $model.pinFolder)

            VStack(alignment: .leading, spacing: 5) {
                Text("Nội dung").font(.system(size: 11)).foregroundStyle(.secondary)
                TextEditor(text: $model.editText)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                    .focused($field, equals: .content)
            }

            HStack {
                Text("Tên, thư mục để trống = không đặt").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                Spacer()
                Button("Huỷ") { model.closeOverlay() }
                Button("Lưu  ⌘↩") { model.saveNewPin() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
        .padding(18)
        .frame(width: 560, height: 380)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { field = .title }
    }
}
