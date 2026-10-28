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
        case merge
        case editor
        case creator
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

    /// Các mục được đánh dấu thêm (⇧↑↓, ⌘-click) để gộp; mục đang chọn luôn được tính.
    public private(set) var markedIDs: Set<Int64> = []
    public var mergeIndex = 0
    /// Nội dung đang soạn trong editor (⌘⇧E) hoặc form tạo mục ghim (⌘N).
    public var editText = ""
    /// Mục đang được sửa — cố định khi mở editor, không theo selection.
    public private(set) var editingID: Int64?

    /// App đang dùng trước khi mở panel (cho tab "App này").
    public private(set) var frontmostBundleID: String?
    public private(set) var frontmostAppName: String?

    /// Tăng khi cần focus lại ô tìm kiếm (mỗi lần mở panel).
    public private(set) var focusToken = 0

    @ObservationIgnored private let store: ClipStore
    @ObservationIgnored public var onPaste: (ClipItem, PasteMode) -> Void = { _, _ in }
    @ObservationIgnored public var onHistoryChanged: () -> Void = {}
    /// Dán một đoạn text mới (kết quả gộp).
    @ObservationIgnored public var onPasteText: (String) -> Void = { _ in }
    /// Ghép các ảnh đã chọn theo bố cục rồi dán (nối ở Task 5).
    @ObservationIgnored public var onCombineImages: ([ClipItem], CombineLayout) -> Void = { _, _ in }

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

    public func prepareForShow(
        frontmostBundleID: String? = nil, frontmostAppName: String? = nil, startOnAppTab: Bool = false
    ) {
        overlay = .none
        errorMessage = nil
        self.frontmostBundleID = frontmostBundleID
        self.frontmostAppName = frontmostAppName
        filter = (startOnAppTab && frontmostBundleID != nil) ? .frontmostApp : .all
        query = ""
        reload(resetSelection: true)
        focusToken += 1
    }

    public func reload(resetSelection: Bool = false) {
        do {
            items = try store.search(query, filter: filter, frontmostBundleID: frontmostBundleID)
            errorMessage = nil
        } catch {
            items = []
            errorMessage = "Không tải được lịch sử: \(error.localizedDescription)"
        }
        if resetSelection || selectedItem == nil {
            selectedID = items.first?.id
            markedIDs = []
        }
        let visible = Set(items.compactMap(\.id))
        markedIDs = markedIDs.intersection(visible)
    }

    // MARK: - Navigation

    public func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        markedIDs = []
        selectedID = items[clampedIndex(offset: delta)].id
    }

    /// ⇧↑ / ⇧↓: mở rộng vùng chọn.
    public func extendSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        if let current = selectedID { markedIDs.insert(current) }
        let next = items[clampedIndex(offset: delta)]
        selectedID = next.id
        if let id = next.id { markedIDs.insert(id) }
    }

    /// ⌘-click: thêm/bỏ một mục khỏi vùng chọn.
    public func toggleMark(id: Int64) {
        if markedIDs.contains(id) {
            markedIDs.remove(id)
        } else {
            markedIDs.insert(id)
        }
    }

    /// Các mục đang chọn (theo thứ tự trong danh sách).
    public var markedItems: [ClipItem] {
        items.filter { item in
            guard let id = item.id else { return false }
            return id == selectedID || markedIDs.contains(id)
        }
    }

    public func isMarked(_ item: ClipItem) -> Bool {
        guard let id = item.id else { return false }
        return markedIDs.contains(id) && id != selectedID
    }

    private func clampedIndex(offset: Int) -> Int {
        min(max((selectedIndex ?? 0) + offset, 0), items.count - 1)
    }

    public func cycleFilter(by delta: Int) {
        let all = ClipFilter.allCases
        let index = all.firstIndex(of: filter) ?? 0
        filter = all[(index + delta + all.count) % all.count]
    }

    // MARK: - Actions

    public func pasteSelected(mode: PasteMode = .original) {
        guard let item = selectedItem else { return }
        // Ảnh/file không có "plain text" → dán bản gốc thay vì ghi chuỗi rỗng.
        let textless = item.kind == .image || item.kind == .file
        onPaste(item, textless && mode == .plainText ? .original : mode)
    }

    public func paste(at index: Int) {
        guard items.indices.contains(index) else { return }
        onPaste(items[index], .original)
    }

    public func togglePin() {
        guard let id = selectedItem?.id else { return }
        togglePin(id: id)
    }

    /// Nút ghim trên từng dòng: không đổi mục đang chọn.
    public func togglePin(id: Int64) {
        guard let item = items.first(where: { $0.id == id }) else { return }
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

    // MARK: - Merge (⌘M)

    private var mergeableItems: [ClipItem] {
        markedItems.filter { $0.kind == .text || $0.kind == .richText || $0.kind == .url }
    }

    /// Mọi mục đang chọn đều là ảnh và có ít nhất 2.
    public var isImageMerge: Bool {
        let marked = markedItems
        return marked.count >= 2 && marked.allSatisfy { $0.kind == .image }
    }

    /// Số lựa chọn trong overlay gộp (bố cục ảnh hoặc ký tự nối).
    private var mergeOptionCount: Int {
        isImageMerge ? CombineLayout.allCases.count : MergeSeparator.allCases.count
    }

    public func openMerge() {
        guard isImageMerge || mergeableItems.count >= 2 else {
            errorMessage = "Chọn ít nhất 2 mục văn bản hoặc 2 ảnh (⇧↑↓ hoặc ⌘-click) để gộp"
            return
        }
        errorMessage = nil
        mergeIndex = 0
        overlay = .merge
    }

    public func moveMerge(by delta: Int) {
        mergeIndex = min(max(mergeIndex + delta, 0), mergeOptionCount - 1)
    }

    public func applySelectedMerge() {
        if isImageMerge {
            apply(CombineLayout.allCases[min(mergeIndex, CombineLayout.allCases.count - 1)])
        } else {
            apply(MergeSeparator.allCases[min(mergeIndex, MergeSeparator.allCases.count - 1)])
        }
    }

    public func apply(_ separator: MergeSeparator) {
        let parts = mergeableItems.map(\.plainText)
        guard parts.count >= 2 else { return }
        overlay = .none
        markedIDs = []
        onPasteText(separator.join(parts))
    }

    /// Đóng overlay, xoá đánh dấu rồi giao các ảnh cho `onCombineImages`.
    public func apply(_ layout: CombineLayout) {
        let images = markedItems.filter { $0.kind == .image }
        guard images.count >= 2 else { return }
        overlay = .none
        markedIDs = []
        onCombineImages(images, layout)
    }

    // MARK: - Editor (⌘⇧E)

    public func openEditor() {
        guard let item = selectedItem, [.text, .richText, .url].contains(item.kind) else { return }
        editText = item.plainText
        editingID = item.id
        errorMessage = nil
        overlay = .editor
    }

    public var editingItem: ClipItem? {
        items.first { $0.id == editingID }
    }

    public func saveEdit() {
        guard let id = editingID else { return }
        do {
            try store.updateContent(id: id, text: editText)
            overlay = .none
            errorMessage = nil
            editingID = nil
            reload()
            selectedID = id
            onHistoryChanged()
        } catch ClipStoreError.emptyContent {
            errorMessage = "Nội dung không được để trống"
        } catch ClipStoreError.notFound {
            errorMessage = "Mục này không còn tồn tại"
        } catch {
            errorMessage = "Không lưu được: \(error.localizedDescription)"
        }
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

    // MARK: - Tạo mục ghim (⌘N)

    public func openCreator() {
        pinTitle = ""
        pinFolder = ""
        editText = ""
        folders = (try? store.folders()) ?? []
        errorMessage = nil
        overlay = .creator
    }

    public func saveNewPin() {
        do {
            let item = try store.createPinned(text: editText, title: pinTitle, folder: pinFolder)
            overlay = .none
            errorMessage = nil
            query = ""
            filter = .pinned
            reload()
            selectedID = item.id
            markedIDs = []
            onHistoryChanged()
        } catch ClipStoreError.emptyContent {
            errorMessage = "Nội dung không được để trống"
        } catch {
            errorMessage = "Không lưu được: \(error.localizedDescription)"
        }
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
