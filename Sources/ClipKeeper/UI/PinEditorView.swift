import ClipKeeperCore
import SwiftUI

/// ⌘E: đặt tên + thư mục cho mục ghim (snippet).
struct PinEditorView: View {
    @Bindable var model: PanelViewModel
    @FocusState private var field: Field?

    private enum Field { case title, folder }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Ghim & đặt tên", systemImage: "pin.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.pin)

            VStack(alignment: .leading, spacing: 5) {
                Text("Tên hiển thị").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Ví dụ: Địa chỉ nhà", text: $model.pinTitle)
                    .textFieldStyle(.roundedBorder)
                    .focused($field, equals: .title)
                    .onSubmit { field = .folder }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Thư mục").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Ví dụ: Cá nhân", text: $model.pinFolder)
                    .textFieldStyle(.roundedBorder)
                    .focused($field, equals: .folder)
                    .onSubmit { model.savePin() }
                if !model.folders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.folders, id: \.self) { folder in
                                Button(folder) { model.pinFolder = folder }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.primary.opacity(model.pinFolder == folder ? 0.18 : 0.07)))
                            }
                        }
                    }
                }
            }

            HStack {
                Text("Để trống = không đặt").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                Spacer()
                Button("Huỷ") { model.closeOverlay() }
                    .keyboardShortcut(.cancelAction)
                Button("Lưu") { model.savePin() }
                    .keyboardShortcut(.defaultAction)
                    .tint(Theme.accent)
            }
        }
        .padding(18)
        .frame(width: 360)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { field = .title }
    }
}
