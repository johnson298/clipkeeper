import AppKit
import ClipKeeperCore
import SwiftUI

enum Theme {
    /// Xanh mòng két giống icon app.
    static let accent = Color(red: 0.13, green: 0.55, blue: 0.62)
    static let pin = Color(red: 0.96, green: 0.66, blue: 0.20)
    static let panelSize = CGSize(width: 780, height: 480)
    static let listWidth: CGFloat = 340
    static let corner: CGFloat = 16

    static func color(for kind: ClipKind) -> Color {
        switch kind {
        case .text: Color(red: 0.42, green: 0.47, blue: 0.56)
        case .richText: Color(red: 0.55, green: 0.40, blue: 0.80)
        case .image: Color(red: 0.93, green: 0.49, blue: 0.24)
        case .file: Color(red: 0.24, green: 0.52, blue: 0.90)
        case .url: accent
        }
    }

    static func symbol(for kind: ClipKind) -> String {
        switch kind {
        case .text: "text.alignleft"
        case .richText: "textformat"
        case .image: "photo"
        case .file: "doc"
        case .url: "link"
        }
    }

    static func kindName(_ kind: ClipKind) -> String {
        switch kind {
        case .text: "Văn bản"
        case .richText: "Văn bản có định dạng"
        case .image: "Ảnh"
        case .file: "File"
        case .url: "Liên kết"
        }
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.unitsStyle = .short
        return f
    }()

    static func relativeTime(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "vừa xong" }
        return relative.localizedString(for: date, relativeTo: Date())
    }

    static let fullDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = "HH:mm, dd/MM/yyyy"
        return f
    }()
}

/// Nền kính mờ của AppKit, tự theo sáng/tối.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    /// `.withinWindow` khi cửa sổ phủ kín màn hình (lớp phủ chụp) — làm mờ nội dung trong cửa sổ thay vì màn nền thật.
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
    }
}

/// Phím dạng "keycap" cho footer gợi ý.
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
    }
}

struct KeyHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            KeyCap(text: keys)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
    }
}
