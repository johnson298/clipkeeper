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

    // MARK: - Khung nhiễu (caret, hover, thanh cuộn overlay)

    private static let noiseColor: (UInt8, UInt8, UInt8) = (1, 254, 128)
    private static let thumbColor: (UInt8, UInt8, UInt8) = (60, 60, 60)
    private static let scrollbarWidth = 6

    /// Khung trang tại `y`; các hàng khung trong `noisy` bị tô màu nhiễu (caret nhấp nháy / hover dưới con trỏ),
    /// `thumb` (hàng khung) vẽ thanh cuộn ở `scrollbarWidth` cột phải.
    private func noisyFrame(y: Int, noisy: Set<Int> = [], thumb: Range<Int>? = nil) -> CGImage {
        let w = Self.width
        var bytes = [UInt8](repeating: 255, count: w * Self.frameHeight * 4)
        for row in 0..<Self.frameHeight {
            let base = noisy.contains(row) ? Self.noiseColor : Self.color(y + row)
            for x in 0..<w {
                let isThumb = thumb?.contains(row) == true && x >= w - Self.scrollbarWidth
                let c = isThumb ? Self.thumbColor : base
                let o = (row * w + x) * 4
                bytes[o] = c.0; bytes[o + 1] = c.1; bytes[o + 2] = c.2
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: w, height: Self.frameHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    @Test func fewNoisyRowsInsideOverlapStillMatch() throws {
        // Caret nhấp nháy: vài hàng trong vùng chồng khác nhau giữa hai khung.
        var s = ScrollStitcher()
        _ = s.add(noisyFrame(y: 0, noisy: Set(100..<104)))
        try #require(s.add(noisyFrame(y: 50)) == .appended(rows: 50))
        let img = try #require(s.makeImage())
        try #require(img.height == 250)
        for row in 200..<250 { #expect(rowColor(img, row) == expected(row), "hàng \(row)") }
    }

    @Test func hoverHighlightChangingUnderCursorStillMatches() {
        // Con trỏ đứng yên ở hàng khung 90…: khung trước tô mục A, khung sau tô mục B (≈8% vùng chồng khác).
        var s = ScrollStitcher()
        _ = s.add(noisyFrame(y: 0, noisy: Set(90..<96)))
        #expect(s.add(noisyFrame(y: 50, noisy: Set(90..<96))) == .appended(rows: 50))
        #expect(s.add(noisyFrame(y: 100, noisy: Set(90..<96))) == .appended(rows: 50))
        #expect(s.height == 300)
    }

    @Test func noisyUnchangedFrameIsUnchanged() {
        var s = ScrollStitcher()
        _ = s.add(noisyFrame(y: 0))
        #expect(s.add(noisyFrame(y: 0, noisy: Set(120..<124))) == .unchanged)
        #expect(s.height == 200)
    }

    @Test func movingOverlayScrollbarIsIgnored() throws {
        // Thanh cuộn overlay ở mép phải chạy theo trang: không được làm mọi hàng chồng khác nhau.
        var s = ScrollStitcher(ignoredTrailingColumns: Self.scrollbarWidth)
        _ = s.add(noisyFrame(y: 0, thumb: 0..<40))
        try #require(s.add(noisyFrame(y: 50, thumb: 17..<57)) == .appended(rows: 50))
        try #require(s.add(noisyFrame(y: 100, thumb: 33..<73)) == .appended(rows: 50))
        let img = try #require(s.makeImage())
        try #require(img.height == 300)
        // Ảnh vẫn giữ nguyên cột thanh cuộn (chỉ bỏ khỏi phép so khớp); cột trái đúng nội dung trang.
        for row in 0..<300 { #expect(rowColor(img, row) == expected(row), "hàng \(row)") }
    }

    @Test func movingScrollbarWithoutIgnoredColumnsIsNoMatch() {
        var s = ScrollStitcher()
        _ = s.add(noisyFrame(y: 0, thumb: 0..<40))
        #expect(s.add(noisyFrame(y: 50, thumb: 17..<57)) == .noMatch)
    }

    static let sidebarWidth = 20

    /// Khung trang tại `y` có cột menu cố định `sidebarWidth` px bên trái (không cuộn theo trang):
    /// 150 hàng đầu là các mục menu (mỗi hàng một màu riêng theo hàng **khung**), phần dưới trống.
    private func sidebarFrame(y: Int) -> CGImage {
        let w = Self.width
        var bytes = [UInt8](repeating: 255, count: w * Self.frameHeight * 4)
        for row in 0..<Self.frameHeight {
            let page = Self.color(y + row)
            let menu: (UInt8, UInt8, UInt8) = row < 150 ? (UInt8(200 - row), 50, UInt8(row)) : (240, 240, 240)
            for x in 0..<w {
                let c = x < Self.sidebarWidth ? menu : page
                let o = (row * w + x) * 4
                bytes[o] = c.0; bytes[o + 1] = c.1; bytes[o + 2] = c.2
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: w, height: Self.frameHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// Màu một pixel (x, row) của ảnh.
    private func pixel(_ image: CGImage, x: Int, row: Int) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let o = row * ctx.bytesPerRow + x * 4
        return [data[o], data[o + 1], data[o + 2]]
    }

    @Test func fixedSidebarInsideSelectionStillStitches() throws {
        // Trang web có cột menu đứng yên bên trái nằm trong vùng chọn: chỉ phần nội dung cuộn.
        var s = ScrollStitcher()
        _ = s.add(sidebarFrame(y: 0))
        try #require(s.add(sidebarFrame(y: 50)) == .appended(rows: 50))
        try #require(s.add(sidebarFrame(y: 100)) == .appended(rows: 50))
        let img = try #require(s.makeImage())
        try #require(img.height == 300)
        for row in 0..<300 { #expect(pixel(img, x: 60, row: row) == expected(row), "hàng \(row)") }
    }

    @Test func fixedSidebarUnchangedFrameIsUnchanged() {
        var s = ScrollStitcher()
        _ = s.add(sidebarFrame(y: 0))
        #expect(s.add(sidebarFrame(y: 0)) == .unchanged)
    }

    @Test func tolerantMatchPrefersBestAlignmentOverSmallestOffset() {
        // Trang thưa: mỗi 40 hàng có một "dòng chữ" 12 hàng, còn lại trống; lệch sai (dy nhỏ) cũng "gần khớp"
        // trên phần trống. Phải chọn lệch thật (dy = 30).
        let page = (0..<200).map { $0 % 40 < 12 ? UInt64(1000 + $0) : 0 }
        var next = Array(page[30..<130])
        next[30] = 999_999 // nhiễu trong vùng chồng: không còn khớp tuyệt đối
        #expect(ScrollStitcher.scrollOffset(previous: Array(page[0..<100]), next: next, minOverlap: 25) == 30)
    }

    @Test func blankEdgesDoNotWinOverNoisyTrueOffset() {
        // Khung trước kết thúc bằng 24 hàng trống, khung sau bắt đầu bằng 24 hàng trống: lệch sai dy = 176
        // khớp tuyệt đối trên phần trống, còn lệch thật dy = 50 có một hàng nhiễu. Không được chọn 176
        // (sẽ lặp lại 126 hàng nội dung).
        let page = (0..<600).map { r -> UInt64 in (50..<74).contains(r) || (176..<200).contains(r) ? 0 : UInt64(r + 1) }
        var next = Array(page[50..<250])
        next[100] = 999_999
        #expect(ScrollStitcher.scrollOffset(previous: Array(page[0..<200]), next: next, minOverlap: 24) == 50)
    }

    @Test func blankOnlyOverlapIsNotTrusted() {
        // Vùng chồng chỉ có hàng trống: không đủ bằng chứng để đoán độ lệch → không ghép (tránh lặp/mất nội dung).
        let previous = (0..<200).map { $0 < 100 ? UInt64($0 + 1) : 0 }
        let next = (0..<200).map { $0 < 190 ? UInt64(0) : UInt64(5_000 + $0) }
        #expect(ScrollStitcher.scrollOffset(previous: previous, next: next, minOverlap: 24) == nil)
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
