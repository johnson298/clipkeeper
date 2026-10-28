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

    // MARK: - Footer

    private static let footerColor: (UInt8, UInt8, UInt8) = (9, 200, 31)
    private static let blankColor: (UInt8, UInt8, UInt8) = (255, 255, 255)

    /// Khung 200 hàng: vùng nội dung lấy từ `page`, `footer` hàng cố định ở đáy.
    private func footerFrame(y: Int, footer: Int, page: (Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
        var rows = (0..<(Self.frameHeight - footer)).map { page(y + $0) }
        rows += Array(repeating: Self.footerColor, count: footer)
        return Self.image(rows: rows)
    }

    @Test func stickyFooterIsNotRepeated() {
        var s = ScrollStitcher()
        _ = s.add(footerFrame(y: 0, footer: 30, page: Self.color))
        #expect(s.add(footerFrame(y: 40, footer: 30, page: Self.color)) == .appended(rows: 40))
        #expect(s.add(footerFrame(y: 80, footer: 30, page: Self.color)) == .appended(rows: 40))
        #expect(s.height == 280)
        let img = s.makeImage()!
        for row in 0..<250 { #expect(rowColor(img, row) == expected(row)) }
        for row in 250..<280 { #expect(rowColor(img, row) == [9, 200, 31]) }
    }

    @Test func footerShrinkKeepsCoincidentallyMatchedRows() {
        // Trang có vùng trống (hàng 140...240) nên đáy hai khung đầu khớp 60 hàng (40 trống + 20 footer thật).
        let page: (Int) -> (UInt8, UInt8, UInt8) = { (140...240).contains($0) ? Self.blankColor : Self.color($0) }
        var s = ScrollStitcher()
        _ = s.add(footerFrame(y: 0, footer: 20, page: page))
        #expect(s.add(footerFrame(y: 40, footer: 20, page: page)) == .appended(rows: 40))
        #expect(s.add(footerFrame(y: 80, footer: 20, page: page)) == .appended(rows: 40))
        #expect(s.height == 280)
        let img = s.makeImage()!
        for row in 0..<260 {
            let c = page(row)
            #expect(rowColor(img, row) == [c.0, c.1, c.2], "hàng \(row)")
        }
        for row in 260..<280 { #expect(rowColor(img, row) == [9, 200, 31]) }
    }

    @Test func reachedLimitLeavesImageConsistent() {
        var s = ScrollStitcher(maxHeight: 200)
        _ = s.add(footerFrame(y: 0, footer: 30, page: Self.color))
        #expect(s.add(footerFrame(y: 40, footer: 30, page: Self.color)) == .reachedLimit)
        #expect(s.height == 200)
        #expect(s.makeImage()?.height == 200)
    }

    // MARK: - Hàm nội bộ

    @Test func rowHashesDistinguishRowsAndMatchAcrossFrames() {
        let a = ScrollStitcher.rowHashes(frame(y: 0))
        let b = ScrollStitcher.rowHashes(frame(y: 50))
        #expect(a.count == 200)
        #expect(Set(a).count == 200)
        #expect(Array(a[50...]) == Array(b[..<150]))
    }

    @Test func scrollOffsetFindsSmallestMatch() {
        let page = (0..<100).map { UInt64($0) }
        #expect(ScrollStitcher.scrollOffset(previous: Array(page[0..<50]), next: Array(page[10..<60]), minOverlap: 5) == 10)
        #expect(ScrollStitcher.scrollOffset(previous: Array(page[0..<50]), next: Array(page[0..<50]), minOverlap: 5) == nil)
        #expect(ScrollStitcher.scrollOffset(previous: Array(page[0..<50]), next: Array(page[48..<98]), minOverlap: 5) == nil)
    }
}
