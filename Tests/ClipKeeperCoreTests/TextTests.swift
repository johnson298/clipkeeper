import Testing
@testable import ClipKeeperCore

@Suite("VietnameseFolding")
struct VietnameseFoldingTests {
    @Test func foldsDiacriticsAndCase() {
        #expect(VietnameseFolding.fold("Địa Chỉ ĐƯỜNG") == "dia chi duong")
    }

    @Test func foldsLowercaseD() {
        #expect(VietnameseFolding.fold("đồng hồ") == "dong ho")
    }

    @Test func keepsEmojiAndAscii() {
        #expect(VietnameseFolding.fold("Hello 👋 World") == "hello 👋 world")
    }

    @Test func emptyStringStaysEmpty() {
        #expect(VietnameseFolding.fold("") == "")
    }
}

@Suite("TextTransform")
struct TextTransformTests {
    private func apply(_ t: TextTransform, _ s: String) -> String {
        t.apply(s).text
    }

    @Test func plainTextIsIdentity() {
        #expect(apply(.plainText, "  a\nb ") == "  a\nb ")
    }

    @Test func trimRemovesSurroundingWhitespace() {
        #expect(apply(.trim, "  \n xin chào \t\n") == "xin chào")
    }

    @Test func removeBlankLines() {
        #expect(apply(.removeBlankLines, "a\n\n  \nb\n\nc") == "a\nb\nc")
    }

    @Test func joinLinesCollapsesToSingleLine() {
        #expect(apply(.joinLines, "a\n  b\r\nc\n\n") == "a b c")
    }

    @Test func upperAndLowerHandleVietnamese() {
        #expect(apply(.upper, "địa chỉ") == "ĐỊA CHỈ")
        #expect(apply(.lower, "ĐỊA CHỈ") == "địa chỉ")
    }

    @Test func titleCaseCapitalizesEachWord() {
        #expect(apply(.titleCase, "nguyễn văn an") == "Nguyễn Văn An")
    }

    @Test func sentenceCaseCapitalizesSentenceStarts() {
        #expect(apply(.sentenceCase, "xin CHÀO. tạm biệt! hẹn gặp? ok") == "Xin chào. Tạm biệt! Hẹn gặp? Ok")
    }

    @Test func removeDiacriticsKeepsCase() {
        #expect(apply(.removeDiacritics, "Đường Lê Lợi") == "Duong Le Loi")
    }

    @Test func urlEncodeAndDecodeRoundTrip() {
        let encoded = apply(.urlEncode, "a b&c=đ")
        #expect(encoded == "a%20b%26c%3D%C4%91")
        #expect(apply(.urlDecode, encoded) == "a b&c=đ")
    }

    @Test func urlDecodeInvalidReturnsOriginalWithWarning() {
        let result = TextTransform.urlDecode.apply("%E0%A4%A")
        #expect(result.text == "%E0%A4%A")
        #expect(result.warning != nil)
    }

    @Test func prettyJSONFormatsValidJSON() {
        #expect(apply(.prettyJSON, #"{"b":1,"a":[1,2]}"#) == "{\n  \"a\" : [\n    1,\n    2\n  ],\n  \"b\" : 1\n}")
    }

    @Test func prettyJSONInvalidReturnsOriginalWithWarning() {
        let result = TextTransform.prettyJSON.apply("{oops")
        #expect(result.text == "{oops")
        #expect(result.warning == "JSON không hợp lệ")
    }

    @Test(arguments: TextTransform.allCases)
    func everyTransformHandlesEmptyString(_ t: TextTransform) {
        #expect(t.apply("").text.isEmpty || t == .prettyJSON)
    }

    @Test func everyTransformHasVietnameseTitle() {
        for t in TextTransform.allCases {
            #expect(!t.title.isEmpty)
        }
    }
}
