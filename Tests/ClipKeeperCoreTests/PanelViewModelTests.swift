import Foundation
import Testing
@testable import ClipKeeperCore

@MainActor
@Suite("PanelViewModel")
struct PanelViewModelTests {
    let store: ClipStore
    let model: PanelViewModel

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ck-panel-\(UUID().uuidString)")
        store = ClipStore(db: try AppDatabase.makeInMemory(), images: ImageStore(directory: dir))
        for (offset, text) in ["một", "hai", "ba"].enumerated() {
            try store.insert(
                CapturedClip(kind: .text, plainText: text, contentHash: text),
                now: Date(timeIntervalSince1970: 1_000 + Double(offset))
            )
        }
        try store.insert(
            CapturedClip(kind: .image, plainText: "", png: Data([1]), contentHash: "img"),
            now: Date(timeIntervalSince1970: 900)
        )
        model = PanelViewModel(store: store)
        model.prepareForShow()
    }

    @Test func showSelectsNewestItem() {
        #expect(model.items.map(\.plainText) == ["ba", "hai", "một", ""])
        #expect(model.selectedItem?.plainText == "ba")
    }

    @Test func moveSelectionClampsToBounds() {
        model.moveSelection(by: -1)
        #expect(model.selectedIndex == 0)
        model.moveSelection(by: 2)
        #expect(model.selectedIndex == 2)
        model.moveSelection(by: 10)
        #expect(model.selectedIndex == 3)
    }

    @Test func typingQueryFiltersAndSelectsFirst() {
        model.moveSelection(by: 2)
        model.query = "hai"
        #expect(model.items.map(\.plainText) == ["hai"])
        #expect(model.selectedItem?.plainText == "hai")
    }

    @Test func prepareForShowClearsQuery() {
        model.query = "hai"
        model.overlay = .transforms
        model.prepareForShow()
        #expect(model.query.isEmpty)
        #expect(model.items.count == 4)
        #expect(model.overlay == .none)
    }

    @Test func cycleFilterWrapsAround() {
        model.cycleFilter(by: -1)
        #expect(model.filter == .pinned)
        model.cycleFilter(by: 1)
        #expect(model.filter == .all)
        model.cycleFilter(by: 1)
        #expect(model.filter == .frontmostApp)
    }

    @Test func pasteSelectedForwardsItemAndMode() {
        var pasted: [(String, PasteMode)] = []
        model.onPaste = { pasted.append(($0.plainText, $1)) }
        model.pasteSelected(mode: .plainText)
        model.paste(at: 2)
        model.paste(at: 99)
        #expect(pasted.map(\.0) == ["ba", "một"])
        #expect(pasted.map(\.1) == [.plainText, .original])
    }

    @Test func togglePinUpdatesStoreAndNotifies() throws {
        var changes = 0
        model.onHistoryChanged = { changes += 1 }
        model.togglePin()
        #expect(model.selectedItem?.isPinned == true)
        model.togglePin()
        #expect(model.selectedItem?.isPinned == false)
        #expect(changes == 2)
    }

    @Test func deleteSelectsNextItem() {
        model.moveSelection(by: 1) // "hai"
        model.deleteSelected()
        #expect(model.items.map(\.plainText) == ["ba", "một", ""])
        #expect(model.selectedItem?.plainText == "một")
    }

    @Test func deleteShortcutIgnoredWhileEditingQuery() {
        model.query = "ba"
        #expect(model.handleDeleteShortcut() == false)
        #expect(model.items.map(\.plainText) == ["ba"])
    }

    @Test func deleteShortcutDeletesWhenQueryEmpty() {
        #expect(model.handleDeleteShortcut() == true)
        #expect(model.items.count == 3)
    }

    @Test func filterShortcutIgnoredWhileEditingQuery() {
        model.query = "ba"
        #expect(model.handleFilterShortcut(by: 1) == false)
        #expect(model.filter == .all)
        model.query = ""
        #expect(model.handleFilterShortcut(by: 1) == true)
        #expect(model.filter == .frontmostApp)
    }

    @Test func deleteLastSelectsPrevious() {
        model.moveSelection(by: 3)
        model.deleteSelected()
        #expect(model.selectedItem?.plainText == "một")
    }

    @Test func transformsUnavailableForImages() {
        model.moveSelection(by: 3)
        model.openTransforms()
        #expect(model.overlay == .none)
    }

    @Test func transformQueryFiltersWithoutDiacritics() {
        model.openTransforms()
        #expect(model.overlay == .transforms)
        model.transformQuery = "bo dau"
        #expect(model.filteredTransforms == [.removeDiacritics])
    }

    @Test func applySelectedTransformPastesTransformed() {
        var pasted: [PasteMode] = []
        model.onPaste = { _, mode in pasted.append(mode) }
        model.openTransforms()
        model.transformQuery = "hoa"
        model.moveTransform(by: 1)
        let expected = model.filteredTransforms[1]
        model.applySelectedTransform()
        #expect(pasted == [.transformed(expected)])
        #expect(model.overlay == .none)
    }

    @Test func invalidTransformShowsWarningAndDoesNotPaste() {
        var pasted = 0
        model.onPaste = { _, _ in pasted += 1 }
        model.openTransforms()
        model.apply(.prettyJSON)
        #expect(pasted == 0)
        #expect(model.errorMessage == "JSON không hợp lệ")
        #expect(model.overlay == .transforms)
    }

    @Test func pinEditorSavesTitleAndFolder() throws {
        model.openPinEditor()
        #expect(model.overlay == .pinEditor)
        model.pinTitle = "Số ba"
        model.pinFolder = "Số"
        model.savePin()
        #expect(model.overlay == .none)
        #expect(model.selectedItem?.title == "Số ba")
        #expect(model.selectedItem?.isPinned == true)
        model.openPinEditor()
        #expect(model.folders == ["Số"])
        #expect(model.pinTitle == "Số ba")
    }

    // MARK: - Tạo mục ghim (⌘N) + nút ghim trên dòng

    @Test func openCreatorStartsWithEmptyDraft() {
        model.editText = "cũ"
        model.pinTitle = "cũ"
        model.openCreator()
        #expect(model.overlay == .creator)
        #expect(model.editText.isEmpty)
        #expect(model.pinTitle.isEmpty)
        #expect(model.pinFolder.isEmpty)
    }

    @Test func saveNewPinShowsPinnedTabAndSelectsItem() {
        var changes = 0
        model.onHistoryChanged = { changes += 1 }
        model.openCreator()
        model.pinTitle = "VCB"
        model.pinFolder = "Ngân hàng"
        model.editText = "0123456789"
        model.saveNewPin()
        #expect(model.overlay == .none)
        #expect(model.filter == .pinned)
        #expect(model.selectedItem?.title == "VCB")
        #expect(model.selectedItem?.plainText == "0123456789")
        #expect(changes == 1)
    }

    @Test func saveNewPinKeepsOverlayOpenWhenTextIsBlank() {
        model.openCreator()
        model.pinTitle = "Trống"
        model.saveNewPin()
        #expect(model.overlay == .creator)
        #expect(model.errorMessage != nil)
        #expect(model.filter == .all)
    }

    @Test func togglePinByIDLeavesSelectionAlone() throws {
        let target = try #require(model.items.first { $0.plainText == "một" })
        model.togglePin(id: target.id!)
        #expect(model.selectedItem?.plainText == "ba")
        #expect(model.items.first { $0.id == target.id }?.isPinned == true)
        model.togglePin(id: target.id!)
        #expect(model.items.first { $0.id == target.id }?.isPinned == false)
    }

    // MARK: - ⇧↩ trên ảnh/file

    @Test func plainTextModeFallsBackToOriginalForImages() {
        var modes: [PasteMode] = []
        model.onPaste = { _, mode in modes.append(mode) }
        model.moveSelection(by: 3) // ảnh
        model.pasteSelected(mode: .plainText)
        #expect(modes == [.original])
    }

    // MARK: - Chọn nhiều + gộp

    @Test func shiftArrowMarksRange() {
        model.extendSelection(by: 1)
        model.extendSelection(by: 1)
        #expect(model.markedItems.map(\.plainText) == ["ba", "hai", "một"])
        #expect(model.selectedItem?.plainText == "một")
    }

    @Test func plainArrowClearsMarks() {
        model.extendSelection(by: 1)
        model.moveSelection(by: 1)
        #expect(model.markedItems.map(\.plainText) == ["một"])
    }

    @Test func toggleMarkAddsAndRemoves() {
        let hai = model.items[1].id!
        model.toggleMark(id: hai)
        #expect(model.markedItems.map(\.plainText) == ["ba", "hai"])
        model.toggleMark(id: hai)
        #expect(model.markedItems.map(\.plainText) == ["ba"])
    }

    @Test func mergeNeedsTwoTextItems() {
        model.openMerge()
        #expect(model.overlay == .none)
        #expect(model.errorMessage != nil)
        model.moveSelection(by: 2)
        model.extendSelection(by: 1) // "một" + ảnh
        model.openMerge()
        #expect(model.overlay == .none)
    }

    @Test func mergePastesJoinedTextInListOrder() {
        var merged: [String] = []
        model.onPasteText = { merged.append($0) }
        model.toggleMark(id: model.items[2].id!) // "một"
        model.toggleMark(id: model.items[3].id!) // ảnh → bỏ qua
        model.openMerge()
        #expect(model.overlay == .merge)
        model.moveMerge(by: 1) // comma
        model.applySelectedMerge()
        #expect(merged == ["ba, một"])
        #expect(model.overlay == .none)
        #expect(model.markedItems.count == 1)
    }

    // MARK: - Sửa nội dung

    @Test func editorSavesNewContent() throws {
        model.openEditor()
        #expect(model.overlay == .editor)
        #expect(model.editText == "ba")
        model.editText = "ba đã sửa"
        model.saveEdit()
        #expect(model.overlay == .none)
        #expect(model.selectedItem?.plainText == "ba đã sửa")
    }

    @Test func editorSavesToItemOpenedEvenIfSelectionMoves() throws {
        model.openEditor() // "ba"
        let editedID = model.selectedID
        model.moveSelection(by: 1)
        model.editText = "ba mới"
        model.saveEdit()
        #expect(try store.item(id: editedID!)?.plainText == "ba mới")
        #expect(model.items.contains { $0.plainText == "hai" })
    }

    @Test func editorReportsDeletedItem() throws {
        model.openEditor()
        try store.delete(id: model.selectedID!)
        model.reload()
        model.editText = "x"
        model.saveEdit()
        #expect(model.overlay == .editor)
        #expect(model.errorMessage == "Mục này không còn tồn tại")
        #expect(!model.items.contains { $0.plainText == "x" })
    }

    @Test func editorUnavailableForImages() {
        model.moveSelection(by: 3)
        model.openEditor()
        #expect(model.overlay == .none)
    }

    @Test func editorBlankShowsError() {
        model.openEditor()
        model.editText = "  "
        model.saveEdit()
        #expect(model.overlay == .editor)
        #expect(model.errorMessage != nil)
    }

    // MARK: - Tab "App này"

    @Test func appTabUsesFrontmostBundle() throws {
        try store.insert(CapturePolicy.textClip("từ code", sourceBundleID: "code"), now: Date(timeIntervalSince1970: 2_000))
        model.prepareForShow(frontmostBundleID: "code", frontmostAppName: "VS Code", startOnAppTab: true)
        #expect(model.filter == .frontmostApp)
        #expect(model.items.map(\.plainText) == ["từ code"])
        #expect(model.frontmostAppName == "VS Code")
        model.prepareForShow(frontmostBundleID: "code", frontmostAppName: "VS Code", startOnAppTab: false)
        #expect(model.filter == .all)
    }

    @Test func pinnedFilterShowsOnlyPinned() {
        model.togglePin()
        model.filter = .pinned
        #expect(model.items.map(\.plainText) == ["ba"])
    }

    @Test func imageMergeOffersLayouts() throws {
        try store.insert(
            CapturedClip(kind: .image, plainText: "", png: Data([2]), contentHash: "img2"),
            now: Date(timeIntervalSince1970: 800)
        )
        model.prepareForShow()
        model.filter = .image
        model.extendSelection(by: 1)
        #expect(model.isImageMerge)
        model.openMerge()
        #expect(model.overlay == .merge)
        model.moveMerge(by: 5)
        #expect(model.mergeIndex == CombineLayout.allCases.count - 1)
        model.mergeIndex = 1
        var received: ([ClipItem], CombineLayout)?
        model.onCombineImages = { received = ($0, $1) }
        model.applySelectedMerge()
        #expect(received?.0.count == 2)
        #expect(received?.1 == .vertical)
        #expect(model.overlay == .none)
        #expect(model.markedItems.count == 1)
    }
}
