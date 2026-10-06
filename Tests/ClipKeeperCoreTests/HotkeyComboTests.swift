import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("HotkeyCombo")
struct HotkeyComboTests {
    @Test func displayOrdersModifiersLikeMacOS() {
        let combo = HotkeyCombo(keyCode: 9, modifiers: [.command, .shift, .control, .option], key: "V")
        #expect(combo.display == "⌃⌥⇧⌘V")
    }

    @Test func carbonModifiersMapping() {
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.command], key: "V").carbonModifiers == 256)
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.shift], key: "V").carbonModifiers == 512)
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.option], key: "V").carbonModifiers == 2048)
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.control], key: "V").carbonModifiers == 4096)
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.command, .shift], key: "V").carbonModifiers == 768)
    }

    @Test func requiresAtLeastOneModifier() {
        #expect(!HotkeyCombo(keyCode: 9, modifiers: [], key: "V").isValid)
        #expect(!HotkeyCombo(keyCode: 9, modifiers: [.shift], key: "V").isValid)
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.command], key: "V").isValid)
        #expect(HotkeyCombo(keyCode: 9, modifiers: [.option, .shift], key: "V").isValid)
    }

    @Test func codableRoundTrip() throws {
        let combo = HotkeyAction.togglePanel.defaultCombo
        let data = try JSONEncoder().encode(combo)
        #expect(try JSONDecoder().decode(HotkeyCombo.self, from: data) == combo)
    }

    @Test func defaultsMatchSpec() {
        #expect(HotkeyAction.togglePanel.defaultCombo.display == "⇧⌘V")
        #expect(HotkeyAction.toggleStack.defaultCombo.display == "⌃⇧⌘V")
        #expect(HotkeyAction.pasteNext.defaultCombo.display == "⌥⌘V")
        #expect(HotkeyAction.splitCopy.defaultCombo.display == "⌃⇧⌘C")
        #expect(HotkeyAction.splitCopy.defaultCombo.keyCode == 8)
    }

    @Test func defaultsAreDistinct() {
        let combos = HotkeyAction.allCases.map(\.defaultCombo)
        #expect(Set(combos).count == combos.count)
    }
}
