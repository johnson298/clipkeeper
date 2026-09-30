import Foundation
import Observation

public enum PasteMode: Equatable, Sendable {
    case original
    case plainText
    case transformed(TextTransform)
}

/// Trạng thái của panel lịch sử: tìm kiếm, lọc, chọn, overlay biến đổi/sửa ghim.
@MainActor
@Observable
public final class PanelViewModel {
    public enum Overlay: Equatable {
        case none
        case transforms
        case pinEditor
    }

    public var query = "" { didSet { if query != oldValue { reload(resetSelection: true) } } }
    public var filter: ClipFilter = .all { didSet { if filter != oldValue { reload(resetSelection: true) } } }
    public private(set) var items: [ClipItem] = []
    public var selectedID: Int64?
    public var overlay: Overlay = .none
    public var errorMessage: String?

    public var transformQuery = "" { didSet { transformIndex = 0 } }
    public var transformIndex = 0
    public var pinTitle = ""
    public var pinFolder = ""
    public private(set) var folders: [String] = []

    /// Tăng khi cần focus lại ô tìm kiếm (mỗi lần mở panel).
    public private(set) var focusToken = 0

    @ObservationIgnored private let store: ClipStore
    @ObservationIgnored public var onPaste: (ClipItem, PasteMode) -> Void = { _, _ in }
    @ObservationIgnored public var onHistoryChanged: () -> Void = {}
    
    public init(store: ClipStore) {
        self.store = store
    }

    public var selectedItem: ClipItem? {
        items.first { $0.id == selectedID }
    }

    public var selectedIndex: Int? {
        items.firstIndex { $0.id == selectedID }
    }

    // MARK: - Lifecycle

    public func prepareForShow() {
        overlay = .none
        errorMessage = nil
        if query.isEmpty {
            reload(resetSelection: true)
        } else {
            query = ""
        }
        focusToken += 1
    }

    public func reload(resetSelection: Bool = false) {
        do {
            items = try store.search(query, filter: filter)
            errorMessage = nil
        } catch {
            items = []
            errorMessage = "Không tải được lịch sử: \(error.localizedDescription)"
        }
        if resetSelection || selectedItem == nil {
            selectedID = items.first?.id
        }
    }

    // MARK: - Navigation

    public func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = selectedIndex ?? 0
        let next = min(max(current + delta, 0), items.count - 1)
        selectedID = items[next].id
    }

    public func cycleFilter(by delta: Int) {
        let all = ClipFilter.allCases
        let index = all.firstIndex(of: filter) ?? 0
        filter = all[(index + delta + all.count) % all.count]
    }

    // MARK: - Actions

    public func pasteSelected(mode: PasteMode = .original) {
        guard let item = selectedItem else { return }
        onPaste(item, mode)
    }

    public func paste(at index: Int) {
        guard items.indices.contains(index) else { return }
        onPaste(items[index], .original)
    }

    public func togglePin() {
        guard let item = selectedItem, let id = item.id else { return }
        perform { try store.setPinned(id: id, !item.isPinned) }
    }

    public func deleteSelected() {
        guard let index = selectedIndex, let id = items[index].id else { return }
        let fallback = items.indices.contains(index + 1) ? items[index + 1].id : (index > 0 ? items[index - 1].id : nil)
        perform { try store.delete(id: id) }
        selectedID = fallback
    }

    /// ⌘⌫: khi đang gõ tìm thì để ô tìm kiếm xử lý (xoá tới đầu dòng), không xoá mục.
    public func handleDeleteShortcut() -> Bool {
        guard query.isEmpty else { return false }
        deleteSelected()
        return true
    }

    /// ⌘← / ⌘→: khi đang gõ tìm thì để ô tìm kiếm di chuyển con trỏ.
    public func handleFilterShortcut(by delta: Int) -> Bool {
        guard query.isEmpty else { return false }
        cycleFilter(by: delta)
        return true
    }

    // MARK: - Transforms (⌘K)

    public var filteredTransforms: [TextTransform] {
        let q = VietnameseFolding.fold(transformQuery.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return TextTransform.allCases }
        return TextTransform.allCases.filter { VietnameseFolding.fold($0.title).contains(q) }
    }

    public func openTransforms() {
        guard let item = selectedItem, item.kind != .image, item.kind != .file else { return }
        transformQuery = ""
        overlay = .transforms
    }

    public func moveTransform(by delta: Int) {
        let count = filteredTransforms.count
        guard count > 0 else { return }
        transformIndex = min(max(transformIndex + delta, 0), count - 1)
    }

    public func applySelectedTransform() {
        let list = filteredTransforms
        guard list.indices.contains(transformIndex) else { return }
        apply(list[transformIndex])
    }

    public func apply(_ transform: TextTransform) {
        guard let item = selectedItem else { return }
        let result = transform.apply(item.plainText)
        if let warning = result.warning {
            errorMessage = warning
            return
        }
        overlay = .none
        onPaste(item, .transformed(transform))
    }

    // MARK: - Pin editor (⌘E)

    public func openPinEditor() {
        guard let item = selectedItem else { return }
        pinTitle = item.title ?? ""
        pinFolder = item.folder ?? ""
        folders = (try? store.folders()) ?? []
        overlay = .pinEditor
    }

    public func savePin() {
        guard let id = selectedItem?.id else { return }
        perform { try store.updatePin(id: id, title: pinTitle, folder: pinFolder) }
        overlay = .none
    }

    public func closeOverlay() {
        overlay = .none
        errorMessage = nil
    }

    // MARK: - Helpers

    private func perform(_ change: () throws -> Void) {
        do {
            try change()
            reload()
            onHistoryChanged()
        } catch {
            errorMessage = "Thao tác thất bại: \(error.localizedDescription)"
        }
    }
}
