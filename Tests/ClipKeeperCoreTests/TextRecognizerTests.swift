import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("TextRecognizer")
struct TextRecognizerTests {
    private func render(_ text: String?) -> CGImage {
        let ctx = CGContext(data: nil, width: 900, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 120))
        if let text {
            let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
            ]
            let line = CTLineCreateWithAttributedString(
                CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary))
            ctx.textPosition = CGPoint(x: 30, y: 40)
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()!
    }

    @Test func recognizesRenderedVietnameseText() async throws {
        let result = try await TextRecognizer.recognize(render("Xin chào ClipKeeper"))
        #expect(result.contains("ClipKeeper"))
        #expect(VietnameseFolding.fold(result).contains("chao"))
    }

    @Test func blankImageReturnsEmpty() async throws {
        #expect(try await TextRecognizer.recognize(render(nil)) == "")
    }

    // MARK: - Xếp dòng (hộp chuẩn hoá của Vision, gốc dưới-trái)

    private func fragment(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat = 0.05) -> TextRecognizer.Fragment {
        TextRecognizer.Fragment(box: CGRect(x: x, y: y, width: w, height: h), text: text)
    }

    @Test func sideBySideColumnsStayOnTheirRows() {
        // Thứ tự Vision trả về bị xáo; cột phải hơi lệch dọc so với cột trái.
        let fragments = [
            fragment("10k", x: 0.6, y: 0.69, w: 0.1),
            fragment("Tên", x: 0.05, y: 0.8, w: 0.2),
            fragment("Táo", x: 0.05, y: 0.7, w: 0.2),
            fragment("Giá", x: 0.6, y: 0.81, w: 0.1),
        ]
        #expect(TextRecognizer.arrange(fragments) == "Tên\tGiá\nTáo\t10k")
    }

    @Test func nearbyFragmentsOnOneLineJoinWithSpace() {
        let fragments = [
            fragment("chào", x: 0.22, y: 0.505, w: 0.12, h: 0.04),
            fragment("Xin", x: 0.1, y: 0.5, w: 0.1, h: 0.04),
        ]
        #expect(TextRecognizer.arrange(fragments) == "Xin chào")
    }

    @Test func fragmentsOverlappingLessThanHalfAreSeparateRows() {
        // Chồng dọc 0,02 / 0,05 = 40% < 50% → hai dòng, trên xuống dưới.
        let fragments = [
            fragment("dưới", x: 0.5, y: 0.47, w: 0.1),
            fragment("trên", x: 0.1, y: 0.5, w: 0.1),
        ]
        #expect(TextRecognizer.arrange(fragments) == "trên\ndưới")
    }

    @Test func noFragmentsIsEmpty() {
        #expect(TextRecognizer.arrange([]) == "")
    }
}
