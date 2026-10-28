import CoreGraphics
import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("ScrollStitcher")
struct ScrollStitcherTests {
    static let width = 100
    static let pageHeight = 600
    static let frameHeight = 200

    /// Màu của hàng `row` trên trang (không lặp theo chỉ số).
    private static func color(_ row: Int) -> (UInt8, UInt8, UInt8) {
        (UInt8(row % 256), UInt8((row / 256) * 40 + 7), UInt8((row * 7) % 251))
    }

    private static func image(rows: [(UInt8, UInt8, UInt8)]) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * rows.count * 4)
        for (y, c) in rows.enumerated() {
            for x in 0..<width {
                let o = (y * width + x) * 4
                bytes[o] = c.0; bytes[o + 1] = c.1; bytes[o + 2] = c.2
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private func frame(y: Int, header: Int = 0) -> CGImage {
        var rows: [(UInt8, UInt8, UInt8)] = (0..<header).map { _ in (250, 3, 99) }
        rows += (0..<(Self.frameHeight - header)).map { Self.color(y + $0) }
        return Self.image(rows: rows)
    }

    private func rowColor(_ image: CGImage, _ row: Int) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let o = row * ctx.bytesPerRow
        return [data[o], data[o + 1], data[o + 2]]
    }

    private func expected(_ row: Int) -> [UInt8] {
        let c = Self.color(row)
        return [c.0, c.1, c.2]
    }

    @Test func firstFrameIsBase() {
        var s = ScrollStitcher()
        #expect(s.add(frame(y: 0)) == .first)
        #expect(s.height == 200)
    }

    @Test func appendsScrolledRows() {
        var s = ScrollStitcher()
        _ = s.add(frame(y: 0))
        #expect(s.add(frame(y: 50)) == .appended(rows: 50))
        #expect(s.height == 250)
        let img = s.makeImage()!
        #expect(img.height == 250)
        #expect(rowColor(img, 249) == expected(249))
        #expect(rowColor(img, 100) == expected(100))
    }

    @Test func unchangedFrameIsIgnored() {
        var s = ScrollStitcher()
        _ = s.add(frame(y: 0))
        #expect(s.add(frame(y: 0)) == .unchanged)
        #expect(s.height == 200)
    }

    @Test func stickyHeaderIsNotRepeated() {
        var s = ScrollStitcher()
        _ = s.add(frame(y: 0, header: 30))
        #expect(s.add(frame(y: 40, header: 30)) == .appended(rows: 40))
        #expect(s.add(frame(y: 80, header: 30)) == .appended(rows: 40))
        #expect(s.height == 280)
        let img = s.makeImage()!
        #expect(rowColor(img, 0) == [250, 3, 99])
        #expect(rowColor(img, 29) == [250, 3, 99])
        // Hàng 30 là nội dung trang y=0 (header chỉ xuất hiện một lần).
        #expect(rowColor(img, 30) == expected(0))
        #expect(rowColor(img, 279) == expected(80 + 169))
    }

    @Test func scrollUpReportsNoMatch() {
        var s = ScrollStitcher()
        _ = s.add(frame(y: 100))
        #expect(s.add(frame(y: 50)) == .noMatch)
        #expect(s.height == 200)
    }

    @Test func jumpTooFarReportsNoMatch() {
        var s = ScrollStitcher()
        _ = s.add(frame(y: 0))
        #expect(s.add(frame(y: 190)) == .noMatch)
        #expect(s.height == 200)
    }

    @Test func stopsAtMaxHeight() {
        var s = ScrollStitcher(maxHeight: 260)
        _ = s.add(frame(y: 0))
        _ = s.add(frame(y: 50))
        #expect(s.add(frame(y: 100)) == .reachedLimit)
        #expect(s.height == 260)
        #expect(s.add(frame(y: 150)) == .reachedLimit)
        #expect(s.makeImage()?.height == 260)
    }

    @Test func differentSizeFrameIsNoMatch() {
        var s = ScrollStitcher()
        _ = s.add(frame(y: 0))
        let other = Self.image(rows: (0..<150).map { Self.color($0) })
        #expect(s.add(other) == .noMatch)
    }
}
