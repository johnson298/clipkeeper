import CoreGraphics
import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("ImageCombiner")
struct ImageCombinerTests {
    private func solid(_ w: Int, _ h: Int, red: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: red, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let o = y * ctx.bytesPerRow + x * 4
        return [Int(data[o]), Int(data[o + 1]), Int(data[o + 2]), Int(data[o + 3])]
    }

    @Test func horizontalScalesToSmallestHeight() {
        let r = ImageCombiner.frames(for: [CGSize(width: 100, height: 50), CGSize(width: 200, height: 200)], layout: .horizontal)
        #expect(r.frames == [CGRect(x: 0, y: 0, width: 100, height: 50), CGRect(x: 112, y: 0, width: 50, height: 50)])
        #expect(r.canvas == CGSize(width: 162, height: 50))
    }

    @Test func verticalScalesToSmallestWidth() {
        let r = ImageCombiner.frames(for: [CGSize(width: 100, height: 50), CGSize(width: 200, height: 200)], layout: .vertical)
        #expect(r.frames == [CGRect(x: 0, y: 0, width: 100, height: 50), CGRect(x: 0, y: 62, width: 100, height: 100)])
        #expect(r.canvas == CGSize(width: 100, height: 162))
    }

    @Test func gridUsesSquareColumns() {
        let sizes = Array(repeating: CGSize(width: 100, height: 100), count: 3)
        let r = ImageCombiner.frames(for: sizes, layout: .grid)
        #expect(r.frames == [
            CGRect(x: 0, y: 0, width: 100, height: 100),
            CGRect(x: 112, y: 0, width: 100, height: 100),
            CGRect(x: 0, y: 112, width: 100, height: 100),
        ])
        #expect(r.canvas == CGSize(width: 212, height: 212))
    }

    @Test func combineFillsGapWithWhite() throws {
        let out = try #require(ImageCombiner.combine([solid(10, 10, red: 1), solid(10, 10, red: 1)], layout: .horizontal))
        #expect(out.width == 32 && out.height == 10)
        #expect(pixel(out, 15, 5) == [255, 255, 255, 255])
        #expect(pixel(out, 5, 5) == [255, 0, 0, 255])
    }

    @Test func combineEmptyReturnsNil() {
        #expect(ImageCombiner.combine([], layout: .grid) == nil)
    }
}
