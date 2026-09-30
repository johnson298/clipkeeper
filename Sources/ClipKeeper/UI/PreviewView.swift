import AppKit
import ClipKeeperCore
import SwiftUI

struct PreviewView: View {
    let item: ClipItem
    let imageURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().opacity(0.6)
            metadata
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .image:
            imagePreview
        case .file:
            filePreview
        case .text, .richText, .url:
            ScrollView {
                Text(item.plainText.prefix(20_000))
                    .font(.system(size: 13, design: item.kind == .url ? .monospaced : .default))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        if let url = imageURL, let image = ThumbnailCache.shared.image(at: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            missing("Không tìm thấy file ảnh")
        }
    }

    private var filePreview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(item.filePaths, id: \.self) { path in
                    let exists = FileManager.default.fileExists(atPath: path)
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 32, height: 32)
                            .opacity(exists ? 1 : 0.4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .font(.system(size: 13, weight: .medium))
                            Text(exists ? path : "File không còn tồn tại")
                                .font(.system(size: 11))
                                .foregroundStyle(exists ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.red))
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    private func missing(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
            Text(text)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var metadata: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            row("Loại", Theme.kindName(item.kind))
            if let app = item.sourceAppName { row("Nguồn", app) }
            row("Lần cuối", Theme.fullDate.string(from: item.lastUsedAt))
            row("Kích thước", sizeDescription)
            if item.useCount > 0 { row("Đã dùng", "\(item.useCount) lần") }
        }
        .font(.system(size: 11))
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(1)
        }
    }

    private var sizeDescription: String {
        switch item.kind {
        case .image:
            if let w = item.imageWidth, let h = item.imageHeight { return "\(w) × \(h) px" }
            return "—"
        case .file:
            return "\(item.filePaths.count) file"
        default:
            let lines = item.plainText.split(whereSeparator: \.isNewline).count
            return "\(item.plainText.count.formatted()) ký tự · \(max(lines, 1)) dòng"
        }
    }
}
