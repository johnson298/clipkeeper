import AppKit
import ClipKeeperCore
import SwiftUI

struct HistoryPanelView: View {
    @Bindable var model: PanelViewModel
    let imageURL: (ClipItem) -> URL?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            filterBar
            Divider().opacity(0.5)
            HStack(spacing: 0) {
                list.frame(width: Theme.listWidth)
                Divider().opacity(0.5)
                preview.frame(maxWidth: .infinity)
            }
            Divider().opacity(0.5)
            footer
        }
        .overlay { overlayContent }
        .overlay(alignment: .bottom) { errorBanner }
        .frame(width: Theme.panelSize.width, height: Theme.panelSize.height)
        .background(VisualEffectBackground(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .onChange(of: model.focusToken, initial: true) { searchFocused = true }
    }

    // MARK: - Header

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.accent)
            TextField("Tìm trong lịch sử clipboard…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .focused($searchFocused)
            Text("\(model.items.count) mục")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(ClipFilter.allCases) { filter in
                let selected = model.filter == filter
                Button { model.filter = filter } label: {
                    HStack(spacing: 4) {
                        if filter == .pinned { Image(systemName: "pin.fill").font(.system(size: 9)) }
                        if filter == .frontmostApp { Image(systemName: "app.badge").font(.system(size: 9)) }
                        Text(title(for: filter))
                    }
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .foregroundStyle(selected ? .white : .primary)
                    .background(
                        Capsule().fill(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.06)))
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
            HStack(spacing: 3) {
                KeyCap(text: "⌘←")
                KeyCap(text: "⌘→")
            }
            .opacity(0.7)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func title(for filter: ClipFilter) -> String {
        guard filter == .frontmostApp, let name = model.frontmostAppName else { return filter.title }
        return name
    }

    // MARK: - List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if model.filter == .pinned {
                        addPinButton
                    }
                    if model.items.isEmpty {
                        emptyState
                    }
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        if showsFolderHeader(at: index) {
                            Text(item.folder ?? "Chưa phân loại")
                                .font(.system(size: 10.5, weight: .semibold))
                                .textCase(.uppercase)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, index == 0 ? 2 : 10)
                                .padding(.bottom, 2)
                        }
                        ClipRowView(
                            item: item, index: index, isSelected: item.id == model.selectedID,
                            isMarked: model.isMarked(item), imageURL: imageURL(item),
                            onTogglePin: { item.id.map(model.togglePin(id:)) }
                        )
                        .id(item.id)
                        .onTapGesture(count: 2) {
                            model.selectedID = item.id
                            model.pasteSelected()
                        }
                        .simultaneousGesture(TapGesture().onEnded { select(item) })
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selectedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    private var addPinButton: some View {
        Button { model.openCreator() } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.pin)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.pin.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    )
                Text("Thêm mục ghim").font(.system(size: 13))
                Spacer()
                KeyCap(text: "⌘N")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 4)
    }

    /// Click thường: chọn. ⌘-click: thêm/bỏ khỏi vùng chọn để gộp.
    private func select(_ item: ClipItem) {
        guard let id = item.id else { return }
        if NSEvent.modifierFlags.contains(.command) {
            model.toggleMark(id: id)
        } else {
            model.moveSelection(by: 0)
            model.selectedID = id
        }
    }

    private func showsFolderHeader(at index: Int) -> Bool {
        guard model.filter == .pinned else { return false }
        return index == 0 || model.items[index - 1].folder != model.items[index].folder
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: model.query.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                .font(.system(size: 26, weight: .light))
            Text(model.query.isEmpty ? "Chưa có gì ở đây" : "Không tìm thấy “\(model.query)”")
                .font(.system(size: 12))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
    }

    @ViewBuilder
    private var preview: some View {
        if let item = model.selectedItem {
            PreviewView(item: item, imageURL: imageURL(item))
                .id(item.id)
        } else {
            Color.clear
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 14) {
            if model.markedItems.count >= 2 {
                KeyHint(keys: "⌘M", label: "Gộp \(model.markedItems.count) mục")
            }
            KeyHint(keys: "↩", label: "Paste")
            KeyHint(keys: "⇧↩", label: "Plain text")
            KeyHint(keys: "⌘K", label: "Biến đổi")
            KeyHint(keys: "⌘P", label: model.selectedItem?.isPinned == true ? "Bỏ ghim" : "Ghim")
            KeyHint(keys: "⌘E", label: "Đặt tên")
            KeyHint(keys: "⌘⇧E", label: "Sửa")
            Spacer()
            KeyHint(keys: "esc", label: "Đóng")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    // MARK: - Overlays

    @ViewBuilder
    private var overlayContent: some View {
        switch model.overlay {
        case .none:
            EmptyView()
        case .transforms:
            dimmed { TransformMenu(model: model) }
        case .pinEditor:
            dimmed { PinEditorView(model: model) }
        case .merge:
            dimmed { MergeMenu(model: model) }
        case .editor:
            dimmed { ContentEditorView(model: model) }
        case .creator:
            dimmed { PinCreatorView(model: model) }
        }
    }

    private func dimmed<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.18)
                .onTapGesture { model.closeOverlay() }
            content()
                .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let message = model.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(message).lineLimit(2)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.red.opacity(0.9)))
            .padding(.bottom, 48)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
