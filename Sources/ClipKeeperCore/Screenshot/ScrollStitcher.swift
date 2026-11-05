import CoreGraphics
import Foundation

/// Ghép các khung chụp liên tiếp (người dùng cuộn tay) thành một ảnh dài.
/// Mỗi khung so với khung **trước**: bỏ header/footer cố định, tìm độ lệch cuộn khớp,
/// rồi nối dải hàng mới vào sau phần thân. Ảnh chỉ được dựng một lần ở `makeImage()`.
/// So khớp chịu sai: caret nhấp nháy, hover dưới con trỏ đứng yên… làm vài hàng chồng khác nhau,
/// nên chỉ cần ≥ `matchRatio` số hàng chồng khớp; thanh cuộn overlay ở mép phải bị loại khỏi phép băm.
/// Chỉ cột **đổi** giữa hai khung mới được băm: cột menu/sidebar đứng yên (trang web, app có cột bên) và lề trống
/// không cuộn theo trang, nếu băm cả hàng thì mọi hàng lệch nhau và không khung nào khớp.
public struct ScrollStitcher {
    public enum AddResult: Equatable, Sendable {
        case first, appended(rows: Int), unchanged, noMatch, reachedLimit
    }

    private static let bytesPerPixel = 4

    /// Tỉ lệ hàng chồng tối thiểu phải khớp. 0,9 (không phải 0,96) vì hover đổi mục dưới con trỏ đứng yên
    /// làm khác ~2 × chiều cao một mục (vd. 2 × 60 px trên ~1.500 hàng chồng ≈ 8%).
    static let defaultMatchRatio = 0.9

    private let maxHeight: Int
    private let minOverlap: Int
    private let ignoredTrailingColumns: Int
    private var width = 0
    private var frameHeight = 0
    /// Byte RGBA các hàng thân (đã loại header lặp và footer của khung cuối).
    private var body = [UInt8]()
    private var bodyRows = 0
    /// Footer lấy từ khung cuối.
    private var footer = [UInt8]()
    private var footerRows = 0
    /// Pixel khung trước (đã chuẩn hoá) — so với khung sau để biết cột nào cuộn.
    private var previousPixels = [UInt8]()
    private var isFull = false

    /// `ignoredTrailingColumns`: số cột pixel ở mép phải bỏ khỏi phép băm hàng (thanh cuộn overlay chạy theo trang).
    public init(maxHeight: Int = 20_000, minOverlap: Int = 24, ignoredTrailingColumns: Int = 0) {
        self.maxHeight = maxHeight
        self.minOverlap = minOverlap
        self.ignoredTrailingColumns = max(0, ignoredTrailingColumns)
    }

    /// Chiều cao (pixel) ảnh ghép hiện tại: thân + footer.
    public var height: Int { bodyRows + footerRows }

    public mutating func add(_ frame: CGImage) -> AddResult {
        if isFull { return .reachedLimit }
        guard let pixels = Self.normalizedPixels(frame) else { return .noMatch }
        if previousPixels.isEmpty { return addFirst(frame, pixels) }
        guard frame.width == width, frame.height == frameHeight else { return .noMatch }

        // Không cột nào đổi → mọi hàng băm rỗng, bằng nhau → `.unchanged`.
        let columns = movingColumns(previous: previousPixels, next: pixels)
        let previousHashes = Self.rowHashes(previousPixels, width: width, height: frameHeight, columns: columns)
        let hashes = Self.rowHashes(pixels, width: width, height: frameHeight, columns: columns)
        switch Self.analyze(previous: previousHashes, next: hashes, minOverlap: minOverlap) {
        case .unchanged:
            return .unchanged
        case .noMatch:
            return .noMatch
        case let .scrolled(dy, newFooter):
            return append(pixels, dy: dy, footerRows: newFooter)
        }
    }

    /// Dựng ảnh từ thân + footer, chép thẳng vào một bộ đệm cấp sẵn (không tạo bản nối `body + footer` trung gian).
    public func makeImage() -> CGImage? {
        guard height > 0 else { return nil }
        var data = Data(capacity: body.count + footer.count)
        data.append(contentsOf: body)
        data.append(contentsOf: footer)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * Self.bytesPerPixel, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: - Thêm khung

    private mutating func addFirst(_ frame: CGImage, _ pixels: [UInt8]) -> AddResult {
        guard frame.height <= maxHeight else { return .noMatch }
        width = frame.width
        frameHeight = frame.height
        body = pixels
        bodyRows = frameHeight
        footer = []
        footerRows = 0
        previousPixels = pixels
        return .first
    }

    private mutating func append(_ pixels: [UInt8], dy: Int, footerRows newFooter: Int) -> AddResult {
        let rowBytes = width * Self.bytesPerPixel
        // Tổng chiều cao hiện tại không đổi khi footer co/giãn, nên chỗ trống tính trước khi sửa thân.
        let room = maxHeight - height
        guard room > 0 else {
            isFull = true
            return .reachedLimit
        }
        if newFooter > footerRows {
            // Hàng đáy thực ra là footer cố định, không thuộc thân.
            let drop = newFooter - footerRows
            body.removeLast(drop * rowBytes)
            bodyRows -= drop
        } else if newFooter < footerRows {
            // Footer cũ khớp ngẫu nhiên (vd. hàng trống): phần dư là nội dung thật, trả về thân.
            let keep = footerRows - newFooter
            body.append(contentsOf: footer[..<(keep * rowBytes)])
            bodyRows += keep
        }
        let rows = min(dy, room)
        let stripEnd = frameHeight - newFooter
        let stripStart = stripEnd - dy
        body.append(contentsOf: pixels[(stripStart * rowBytes)..<((stripStart + rows) * rowBytes)])
        bodyRows += rows
        footer = Array(pixels[(stripEnd * rowBytes)...])
        footerRows = newFooter
        previousPixels = pixels
        if rows < dy {
            isFull = true
            return .reachedLimit
        }
        return .appended(rows: rows)
    }

    // MARK: - Thuật toán so khớp

    enum Analysis: Equatable {
        case unchanged, noMatch, scrolled(dy: Int, footer: Int)
    }

    /// Số hàng "có thông tin" tối thiểu trong vùng chồng để tin một độ lệch.
    static let minInformativeRows = 8

    /// Phân tích hai khung cùng kích thước: header/footer cố định (khớp tuyệt đối) rồi độ lệch cuộn.
    /// Chỉ hàng "có thông tin" (khác hàng ngay trên nó trong khung sau) được tính: dải trống/đồng màu khớp ở
    /// mọi độ lệch nên không phải bằng chứng. Độ lệch hợp lệ cần ≥ `minInformativeRows` hàng như vậy và
    /// ≥ `matchRatio` trong số đó khớp; chọn độ lệch có **nhiều hàng khớp nhất** (vùng chồng dài thắng vùng chồng
    /// ngắn khớp tuyệt đối), hoà thì tỉ lệ cao hơn, rồi lệch nhỏ hơn. Khung gần như đứng yên là `.unchanged`.
    static func analyze(previous: [UInt64], next: [UInt64], minOverlap: Int,
                        matchRatio: Double = defaultMatchRatio) -> Analysis {
        let h = previous.count
        guard h == next.count, h > 0 else { return .noMatch }
        var header = 0
        while header < h, previous[header] == next[header] { header += 1 }
        var footer = 0
        while footer < h - header, previous[h - 1 - footer] == next[h - 1 - footer] { footer += 1 }
        if header + footer >= h { return .unchanged }

        let informative = (0..<h).map { $0 == 0 || next[$0] != next[$0 - 1] }
        let band = header..<(h - footer)
        let maxDy = band.count - minOverlap
        var best: OffsetScore?
        if maxDy >= 1 {
            for dy in 1...maxDy {
                let score = OffsetScore(dy: dy, previous, next, informative,
                                        rows: band.lowerBound..<(band.upperBound - dy))
                if score.isTrusted(matchRatio), score.isBetter(than: best) { best = score }
            }
        }
        let still = OffsetScore(dy: 0, previous, next, informative, rows: 0..<h)
        if still.isTrusted(matchRatio), !(best.map { $0.isBetter(than: still) } ?? false) { return .unchanged }
        if let best { return .scrolled(dy: best.dy, footer: footer) }
        return .noMatch
    }

    /// Kết quả so khớp một độ lệch: chỉ đếm hàng có thông tin.
    private struct OffsetScore {
        let dy: Int
        let informative: Int
        let matched: Int

        init(dy: Int, _ previous: [UInt64], _ next: [UInt64], _ isInformative: [Bool], rows: Range<Int>) {
            var informative = 0, matched = 0
            for i in rows where isInformative[i] {
                informative += 1
                if next[i] == previous[i + dy] { matched += 1 }
            }
            self.dy = dy
            self.informative = informative
            self.matched = matched
        }

        var fraction: Double { informative > 0 ? Double(matched) / Double(informative) : 0 }

        func isTrusted(_ ratio: Double) -> Bool {
            informative >= ScrollStitcher.minInformativeRows && fraction >= ratio
        }

        /// Nhiều hàng khớp hơn thắng; hoà thì tỉ lệ cao hơn; hoà nữa thì lệch nhỏ hơn.
        func isBetter(than other: OffsetScore?) -> Bool {
            guard let other else { return true }
            if matched != other.matched { return matched > other.matched }
            if fraction != other.fraction { return fraction > other.fraction }
            return dy < other.dy
        }
    }

    /// Độ lệch cuộn (số hàng mới) giữa hai khung, hoặc nil nếu không khớp / không đổi.
    static func scrollOffset(previous: [UInt64], next: [UInt64], minOverlap: Int) -> Int? {
        if case let .scrolled(dy, _) = analyze(previous: previous, next: next, minOverlap: minOverlap) {
            return dy
        }
        return nil
    }

    // MARK: - Băm hàng

    /// Băm FNV-1a 64-bit từng hàng, trên byte RGBA đã chuẩn hoá (mọi cột).
    static func rowHashes(_ image: CGImage) -> [UInt64] {
        guard let pixels = normalizedPixels(image) else { return [] }
        return rowHashes(pixels, width: image.width, height: image.height, columns: [0..<image.width])
    }

    /// Các dải cột khác nhau giữa hai khung (đã bỏ `ignoredTrailingColumns` cột phải, tối đa nửa chiều rộng).
    private func movingColumns(previous: [UInt8], next: [UInt8]) -> [Range<Int>] {
        let checked = width - min(ignoredTrailingColumns, width / 2)
        let rowBytes = width * Self.bytesPerPixel
        var moving = [Bool](repeating: false, count: checked)
        var remaining = checked
        for y in 0..<frameHeight where remaining > 0 {
            for x in 0..<checked where !moving[x] {
                let o = y * rowBytes + x * Self.bytesPerPixel
                if previous[o] != next[o] || previous[o + 1] != next[o + 1]
                    || previous[o + 2] != next[o + 2] || previous[o + 3] != next[o + 3] {
                    moving[x] = true
                    remaining -= 1
                }
            }
        }
        var ranges = [Range<Int>]()
        var start: Int?
        for x in 0...checked {
            let isMoving = x < checked && moving[x]
            if isMoving, start == nil { start = x }
            if !isMoving, let s = start { ranges.append(s..<x); start = nil }
        }
        return ranges
    }

    private static func rowHashes(_ pixels: [UInt8], width: Int, height: Int, columns: [Range<Int>]) -> [UInt64] {
        let rowBytes = width * bytesPerPixel
        return (0..<height).map { y in
            var hash: UInt64 = 0xcbf29ce484222325
            for range in columns {
                let start = y * rowBytes + range.lowerBound * bytesPerPixel
                for i in start..<(start + range.count * bytesPerPixel) {
                    hash = (hash ^ UInt64(pixels[i])) &* 0x100000001b3
                }
            }
            return hash
        }
    }

    /// Vẽ khung vào bitmap RGBA8 premultipliedLast (sRGB), không đệm cuối hàng.
    private static func normalizedPixels(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * bytesPerPixel)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * bytesPerPixel, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? bytes : nil
    }
}
