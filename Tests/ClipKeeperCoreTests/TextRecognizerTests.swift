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
}
