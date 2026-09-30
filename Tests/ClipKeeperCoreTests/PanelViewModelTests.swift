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
        #expect(model.filter == .text)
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
        #expect(model.filter == .text)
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

    @Test func pinnedFilterShowsOnlyPinned() {
        model.togglePin()
        model.filter = .pinned
        #expect(model.items.map(\.plainText) == ["ba"])
    }
}
