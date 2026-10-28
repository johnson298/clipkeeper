import AppKit
import ClipKeeperCore
import SwiftUI

/// Trạng thái thanh công cụ vẽ (⌥⌘2): công cụ, màu, độ dày và tập nét.
/// Các callback `@ObservationIgnored` do `AnnotationInteraction` gắn vào.
@MainActor
@Observable
final class AnnotationToolbarModel {
    var tool: AnnotationTool { didSet { onStyleChanged() } }
    var colorIndex: Int { didSet { onStyleChanged() } }
    var width: StrokeWidth { didSet { onStyleChanged() } }
    var document = AnnotationDocument() { didSet { onDocumentChanged() } }

    @ObservationIgnored var onAction: (OverlayAction) -> Void = { _ in }
    @ObservationIgnored var onCancel: () -> Void = {}
    @ObservationIgnored var onStyleChanged: () -> Void = {}
    @ObservationIgnored var onDocumentChanged: () -> Void = {}
    /// Trước undo/redo: chốt chữ đang gõ để thao tác áp lên tập nét đầy đủ.
    @ObservationIgnored var onWillChangeHistory: () -> Void = {}

    init(tool: AnnotationTool, colorIndex: Int, width: StrokeWidth) {
        self.tool = tool
        self.colorIndex = RGBAColor.palette.indices.contains(colorIndex) ? colorIndex : 0
        self.width = width
    }

    var color: RGBAColor { RGBAColor.palette[colorIndex] }

    func undo() {
        onWillChangeHistory()
        document.undo()
    }

    func redo() {
        onWillChangeHistory()
        document.redo()
    }
}

/// Thanh công cụ nằm cạnh vùng chọn: 9 công cụ · 8 màu · 3 độ dày · undo/redo · copy/lưu/in/ghim/đóng.
struct AnnotationToolbar: View {
    let model: AnnotationToolbarModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AnnotationTool.allCases, id: \.self) { tool in
                ToolbarIconButton(symbol: Self.symbol(for: tool), help: Self.name(for: tool),
                                  isSelected: model.tool == tool) { model.tool = tool }
            }
            ToolbarDivider()
            ForEach(RGBAColor.palette.indices, id: \.self) { index in
                ColorDot(color: RGBAColor.palette[index], help: Self.colorNames[index],
                         isSelected: model.colorIndex == index) { model.colorIndex = index }
            }
            ToolbarDivider()
            ForEach(StrokeWidth.allCases, id: \.self) { width in
                WidthButton(width: width, isSelected: model.width == width) { model.width = width }
            }
            ToolbarDivider()
            ToolbarIconButton(symbol: "arrow.uturn.backward", help: "Hoàn tác (⌘Z)",
                              isEnabled: model.document.canUndo) { model.undo() }
            ToolbarIconButton(symbol: "arrow.uturn.forward", help: "Làm lại (⇧⌘Z)",
                              isEnabled: model.document.canRedo) { model.redo() }
            ToolbarDivider()
            ToolbarIconButton(symbol: "doc.on.doc", help: "Copy và đóng (⌘C hoặc ↩)") { model.onAction(.copy) }
            ToolbarIconButton(symbol: "square.and.arrow.down", help: "Lưu vào thư mục ảnh chụp (⌘S)") { model.onAction(.save) }
            ToolbarIconButton(symbol: "printer", help: "In (⌘P)") { model.onAction(.print) }
            ToolbarIconButton(symbol: "pin", help: "Ghim nổi trên màn hình (không phím tắt)") { model.onAction(.pin) }
            ToolbarIconButton(symbol: "xmark", help: "Đóng, không lưu (Esc)") { model.onCancel() }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(VisualEffectBackground(material: .hudWindow, blendingMode: .withinWindow))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    static let colorNames = ["Đỏ", "Cam", "Vàng", "Xanh lá", "Xanh dương", "Tím", "Đen", "Trắng"]

    static func name(for tool: AnnotationTool) -> String {
        switch tool {
        case .arrow: "Mũi tên — kéo để vẽ (giữ Space + kéo: dời vùng)"
        case .line: "Đường thẳng — kéo để vẽ"
        case .rectangle: "Khung chữ nhật — kéo để vẽ"
        case .ellipse: "Elip — kéo để vẽ"
        case .pen: "Bút — kéo để vẽ tự do"
        case .highlighter: "Bút dạ quang — kéo để tô"
        case .text: "Chữ — click để gõ, ↩ xuống dòng, Esc chốt"
        case .blur: "Làm mờ — kéo khung cần che"
        case .counter: "Đánh số — click để đặt số tiếp theo"
        }
    }

    static func symbol(for tool: AnnotationTool) -> String {
        switch tool {
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .blur: "checkerboard.rectangle"
        case .counter: "1.circle"
        }
    }
}

// MARK: - Thành phần

private enum ToolbarStyle {
    static let buttonSize: CGFloat = 28
    static let corner: CGFloat = 6
}

private struct ToolbarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 4)
    }
}

/// Nền chung cho nút: tô màu nhấn khi đang chọn, sáng nhẹ khi rê chuột.
private struct ToolbarButtonChrome<Content: View>: View {
    let help: String
    var isSelected = false
    var isEnabled = true
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: ToolbarStyle.buttonSize, height: ToolbarStyle.buttonSize)
                .background(
                    RoundedRectangle(cornerRadius: ToolbarStyle.corner, style: .continuous)
                        .fill(fill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { isHovered = $0 }
        .help(help)
    }

    private var fill: Color {
        if isSelected { return Theme.accent }
        return isHovered && isEnabled ? Color.white.opacity(0.12) : .clear
    }
}

private struct ToolbarIconButton: View {
    let symbol: String
    let help: String
    var isSelected = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        ToolbarButtonChrome(help: help, isSelected: isSelected, isEnabled: isEnabled, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.88))
        }
    }
}

private struct ColorDot: View {
    let color: RGBAColor
    let help: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 20, height: 20)
                Circle()
                    .fill(Color(cgColor: color.cgColor))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                    .frame(width: 13, height: 13)
            }
            .frame(width: 22, height: ToolbarStyle.buttonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("Màu \(help.lowercased())")
    }
}

private struct WidthButton: View {
    let width: StrokeWidth
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        ToolbarButtonChrome(help: Self.help(width), isSelected: isSelected, action: action) {
            Circle()
                .fill(Color.white.opacity(isSelected ? 1 : 0.88))
                .frame(width: Self.dot(width), height: Self.dot(width))
        }
    }

    private static func dot(_ width: StrokeWidth) -> CGFloat {
        switch width {
        case .thin: 4
        case .medium: 7
        case .thick: 11
        }
    }

    private static func help(_ width: StrokeWidth) -> String {
        switch width {
        case .thin: "Nét mảnh"
        case .medium: "Nét vừa"
        case .thick: "Nét dày"
        }
    }
}
