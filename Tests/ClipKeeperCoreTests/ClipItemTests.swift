import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("ClipItem")
struct ClipItemTests {
    private func item(_ kind: ClipKind = .text, text: String = "", title: String? = nil,
                      width: Int? = nil, height: Int? = nil) -> ClipItem {
        ClipItem(
            id: 1, kind: kind, plainText: text, richData: nil, richType: nil, imagePath: nil,
            imageWidth: width, imageHeight: height, filePaths: [], sourceBundleID: nil, sourceAppName: nil,
            contentHash: "h", createdAt: .now, lastUsedAt: .now, useCount: 0, isPinned: title != nil,
            title: title, folder: nil, searchText: ""
        )
    }

    @Test func titleWinsOverContent() {
        #expect(item(text: "123 Lê Lợi", title: "Địa chỉ").displayTitle == "Địa chỉ")
    }

    @Test func emptyTitleFallsBackToContent() {
        #expect(item(text: "abc", title: "").displayTitle == "abc")
    }

    @Test func usesFirstNonBlankLineTrimmed() {
        #expect(item(text: "\n   \n   xin chào  \ndòng hai").displayTitle == "xin chào")
    }

    @Test func truncatesLongFirstLine() {
        #expect(item(text: String(repeating: "a", count: 500)).displayTitle.count == 200)
    }

    @Test func imageTitleShowsSize() {
        #expect(item(.image, width: 1280, height: 720).displayTitle == "Ảnh 1280×720")
        #expect(item(.image).displayTitle == "Ảnh")
    }

    @Test func blankTextGivesEmptyTitle() {
        #expect(item(text: "  \n ").displayTitle == "")
    }

    @Test func searchTextFoldsAllParts() {
        let text = ClipItem.makeSearchText(plainText: "Nội dung", title: "Tiêu Đề", folder: "Thư mục")
        #expect(text == "tieu de thu muc noi dung")
    }

    @Test func searchTextCapsLength() {
        let text = ClipItem.makeSearchText(plainText: String(repeating: "x", count: 200_000), title: nil, folder: nil)
        #expect(text.count == ClipItem.maxSearchTextLength)
    }
}
