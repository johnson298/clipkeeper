import SwiftUI

/// Gợi ý các thư mục ghim đã có; bấm để chọn.
struct FolderChips: View {
    let folders: [String]
    @Binding var selection: String

    var body: some View {
        if !folders.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(folders, id: \.self) { folder in
                        Button(folder) { selection = folder }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.primary.opacity(selection == folder ? 0.18 : 0.07)))
                    }
                }
            }
        }
    }
}
