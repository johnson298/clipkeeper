import CoreGraphics
import Foundation

/// Ghép các khung chụp liên tiếp (người dùng cuộn tay) thành một ảnh dài.
/// Mỗi khung so với khung **trước**: bỏ header/footer cố định, tìm độ lệch cuộn khớp,
/// rồi nối dải hàng mới vào sau phần thân. Ảnh chỉ được dựng một lần ở `makeImage()`.
/// So khớp chịu sai: caret nhấp nháy, hover dưới con trỏ đứng yên… làm vài hàng chồng khác nhau,
/// nên chỉ cần ≥ `matchRatio` số hàng chồng khớp; thanh cuộn overlay ở mép phải bị loại khỏi phép băm.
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
    private var previousHashes = [UInt64]()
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
        if previousHashes.isEmpty { return addFirst(frame, pixels) }
        guard frame.width == width, frame.height == frameHeight else { return .noMatch }

        let hashes = rowHashes(pixels)
        switch Self.analyze(previous: previousHashes, next: hashes, minOverlap: minOverlap) {
        case .unchanged:
            return .unchanged
        case .noMatch:
            return .noMatch
        case let .scrolled(dy, newFooter):
            return append(pixels, hashes: hashes, dy: dy, footerRows: newFooter)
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
        previousHashes = rowHashes(pixels)
        return .first
    }

    private mutating func append(_ pixels: [UInt8], hashes: [UInt64], dy: Int, footerRows newFooter: Int) -> AddResult {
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
        previousHashes = hashes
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

    /// Phân tích hai khung cùng kích thước: header/footer cố định (khớp tuyệt đối) rồi độ lệch cuộn.
    /// Ưu tiên độ lệch nhỏ nhất khớp tuyệt đối; không có thì lấy độ lệch có tỉ lệ hàng khớp cao nhất (≥ `matchRatio`,
    /// hoà thì lệch nhỏ hơn). Khung gần như đứng yên (≥ `matchRatio` hàng trùng tại chỗ) là `.unchanged`.
    static func analyze(previous: [UInt64], next: [UInt64], minOverlap: Int,
                        matchRatio: Double = defaultMatchRatio) -> Analysis {
        let h = previous.count
        guard h == next.count, h > 0 else { return .noMatch }
        var header = 0
        while header < h, previous[header] == next[header] { header += 1 }
        var footer = 0
        while footer < h - header, previous[h - 1 - footer] == next[h - 1 - footer] { footer += 1 }
        if header + footer >= h { return .unchanged }

        let band = header..<(h - footer)
        let maxDy = band.count - minOverlap
        if maxDy >= 1, let dy = exactOffset(previous, next, band: band, maxDy: maxDy) {
            return .scrolled(dy: dy, footer: footer)
        }
        let still = matchFraction(previous, next, rows: 0..<h, dy: 0)
        let best = maxDy >= 1 ? bestTolerantOffset(previous, next, band: band, maxDy: maxDy) : nil
        if still >= matchRatio, still >= (best?.fraction ?? 0) { return .unchanged }
        if let best, best.fraction >= matchRatio { return .scrolled(dy: best.dy, footer: footer) }
        return .noMatch
    }

    /// Độ lệch nhỏ nhất mà mọi hàng chồng trong `band` khớp tuyệt đối.
    private static func exactOffset(_ previous: [UInt64], _ next: [UInt64], band: Range<Int>, maxDy: Int) -> Int? {
        (1...maxDy).first { dy in
            next[band.lowerBound..<(band.upperBound - dy)] == previous[(band.lowerBound + dy)..<band.upperBound]
        }
    }

    /// Độ lệch có tỉ lệ hàng chồng khớp cao nhất (hoà thì lệch nhỏ hơn).
    private static func bestTolerantOffset(_ previous: [UInt64], _ next: [UInt64], band: Range<Int>,
                                           maxDy: Int) -> (dy: Int, fraction: Double)? {
        var best: (dy: Int, fraction: Double)?
        for dy in 1...maxDy {
            let fraction = matchFraction(previous, next, rows: band.lowerBound..<(band.upperBound - dy), dy: dy)
            if fraction > (best?.fraction ?? 0) { best = (dy, fraction) }
        }
        return best
    }

    /// Tỉ lệ hàng `i` trong `rows` có `next[i] == previous[i + dy]`.
    private static func matchFraction(_ previous: [UInt64], _ next: [UInt64], rows: Range<Int>, dy: Int) -> Double {
        guard !rows.isEmpty else { return 0 }
        var matches = 0
        for i in rows where next[i] == previous[i + dy] { matches += 1 }
        return Double(matches) / Double(rows.count)
    }

    /// Độ lệch cuộn (số hàng mới) giữa hai khung, hoặc nil nếu không khớp / không đổi.
    static func scrollOffset(previous: [UInt64], next: [UInt64], minOverlap: Int) -> Int? {
        if case let .scrolled(dy, _) = analyze(previous: previous, next: next, minOverlap: minOverlap) {
            return dy
        }
        return nil
    }

    // MARK: - Băm hàng

    /// Băm FNV-1a 64-bit từng hàng, trên byte RGBA đã chuẩn hoá.
    static func rowHashes(_ image: CGImage) -> [UInt64] {
        guard let pixels = normalizedPixels(image) else { return [] }
        return rowHashes(pixels, width: image.width, height: image.height)
    }

    /// Băm từng hàng của khung đang ghép, bỏ `ignoredTrailingColumns` cột phải (tối đa nửa chiều rộng).
    private func rowHashes(_ pixels: [UInt8]) -> [UInt64] {
        let hashed = width - min(ignoredTrailingColumns, width / 2)
        return Self.rowHashes(pixels, width: width, height: frameHeight, hashedColumns: hashed)
    }

    private static func rowHashes(_ pixels: [UInt8], width: Int, height: Int, hashedColumns: Int? = nil) -> [UInt64] {
        let rowBytes = width * bytesPerPixel
        let hashedBytes = (hashedColumns ?? width) * bytesPerPixel
        return (0..<height).map { y in
            var hash: UInt64 = 0xcbf29ce484222325
            for i in (y * rowBytes)..<(y * rowBytes + hashedBytes) {
                hash = (hash ^ UInt64(pixels[i])) &* 0x100000001b3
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
