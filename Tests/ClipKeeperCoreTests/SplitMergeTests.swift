import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("Split & Merge")
struct SplitMergeTests {
    @Test func splitDropsBlankLinesAndTrims() {
        #expect(TextSplitter.lines("  a \n\n b\r\n\t\nc  ") == ["a", "b", "c"])
    }

    @Test func splitSingleLineGivesOneItem() {
        #expect(TextSplitter.lines("chỉ một dòng") == ["chỉ một dòng"])
    }

    @Test func splitEmptyGivesNothing() {
        #expect(TextSplitter.lines(" \n \n").isEmpty)
    }

    @Test(arguments: [
        (MergeSeparator.newline, "a\nb\nc"),
        (MergeSeparator.comma, "a, b, c"),
        (MergeSeparator.space, "a b c"),
        (MergeSeparator.tab, "a\tb\tc"),
    ])
    func mergeJoinsWithSeparator(_ separator: MergeSeparator, _ expected: String) {
        #expect(separator.join(["a", "b", "c"]) == expected)
    }

    @Test func mergeSeparatorsHaveTitles() {
        #expect(MergeSeparator.allCases.allSatisfy { !$0.title.isEmpty })
    }

    @Test func textClipDetectsURL() {
        let clip = CapturePolicy.textClip("https://topid.vn", sourceBundleID: "a", sourceAppName: "A")
        #expect(clip.kind == .url)
        #expect(clip.sourceAppName == "A")
    }

    @Test func textClipHashMatchesCapturedText() throws {
        let snapshot = PasteboardSnapshot(types: [PasteboardTypes.string], string: "xin chào")
        guard case let .capture(captured) = CapturePolicy.evaluate(
            snapshot, settings: CaptureSettings(isPaused: false, ignoredBundleIDs: [])
        ) else {
            Issue.record("expected capture")
            return
        }
        #expect(CapturePolicy.textClip("xin chào").contentHash == captured.contentHash)
        #expect(CapturePolicy.textClip("xin chào").kind == .text)
    }
}
