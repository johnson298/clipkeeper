import CoreGraphics
import Foundation
import Testing
@testable import ClipKeeperCore

@Suite("DesktopComposer")
struct DesktopComposerTests {
    // MARK: - Helpers

    private func makeContext(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private func solid(_ w: Int, _ h: Int, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let ctx = makeContext(w, h)
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// Pixel RGBA tại (x, y) gốc trên-trái.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let ctx = makeContext(image.width, image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let o = y * ctx.bytesPerRow + x * 4
        return [Int(data[o]), Int(data[o + 1]), Int(data[o + 2]), Int(data[o + 3])]
    }

    private static let red = [255, 0, 0, 255]
    private static let blue = [0, 0, 255, 255]
    private static let black = [0, 0, 0, 255]

    /// Màn trái Retina (2×) đỏ 10×10 điểm, màn phải thường (1×) xanh 10×5 điểm, đỉnh thẳng hàng.
    private func retinaAndExternal() -> [DesktopScreenImage] {
        [
            DesktopScreenImage(image: solid(20, 20, 1, 0, 0), scale: 2, frame: CGRect(x: 0, y: 0, width: 10, height: 10)),
            DesktopScreenImage(image: solid(10, 5, 0, 0, 1), scale: 1, frame: CGRect(x: 10, y: 0, width: 10, height: 5)),
        ]
    }

    // MARK: - DesktopLayout

    @Test("Hai màn cạnh nhau, đỉnh thẳng hàng: khung lật theo gốc trên-trái của cả bàn làm việc")
    func layoutSideBySide() {
        let layout = DesktopLayout(screenFrames: [
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: 1512, y: -98, width: 1920, height: 1080),
        ])
        #expect(layout.bounds == CGRect(x: 0, y: 0, width: 3432, height: 1080))
        #expect(layout.frames == [
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: 1512, y: 0, width: 1920, height: 1080),
        ])
    }

    @Test("Màn phụ đặt phía trên, lệch trái: màn chính nằm dưới, dịch phải")
    func layoutExternalAbove() {
        let layout = DesktopLayout(screenFrames: [
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: -200, y: 982, width: 1920, height: 1080),
        ])
        #expect(layout.bounds == CGRect(x: 0, y: 0, width: 1920, height: 2062))
        #expect(layout.frames == [
            CGRect(x: 200, y: 1080, width: 1512, height: 982),
            CGRect(x: 0, y: 0, width: 1920, height: 1080),
        ])
    }

    @Test("Đổi vùng trên bàn làm việc về khung toàn cục Cocoa (gốc dưới-trái)")
    func layoutGlobalFrame() {
        let layout = DesktopLayout(screenFrames: [
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: -200, y: 982, width: 1920, height: 1080),
        ])
        // Vùng 100×50 ở góc trên-trái màn chính.
        let global = layout.globalFrame(of: CGRect(x: 200, y: 1080, width: 100, height: 50))
        #expect(global == CGRect(x: 0, y: 932, width: 100, height: 50))
    }

    // MARK: - Ghép ảnh

    @Test("Vùng vắt qua hai màn khác độ nét: xuất theo tỉ lệ lớn nhất, mỗi nửa lấy đúng màn của nó")
    func stitchMixedScales() throws {
        let image = try #require(DesktopComposer.compose(
            screens: retinaAndExternal(), selection: CGRect(x: 5, y: 1, width: 10, height: 4), annotations: []))
        #expect(image.width == 20)
        #expect(image.height == 8)
        #expect(pixel(image, 2, 2) == Self.red)
        #expect(pixel(image, 17, 2) == Self.blue)
    }

    @Test("Phần vùng chọn không thuộc màn nào thì tô đen")
    func stitchFillsGapBlack() throws {
        // Màn phải chỉ cao 5 điểm: góc dưới-phải vùng chọn rơi vào khoảng trống.
        let image = try #require(DesktopComposer.compose(
            screens: retinaAndExternal(), selection: CGRect(x: 5, y: 2, width: 10, height: 6), annotations: []))
        #expect(image.width == 20)
        #expect(image.height == 12)
        #expect(pixel(image, 2, 10) == Self.red)
        #expect(pixel(image, 17, 2) == Self.blue)
        #expect(pixel(image, 17, 10) == Self.black)
    }

    @Test("Vùng gọn trong một màn: xuất đúng độ nét của màn đó như chụp một màn")
    func singleScreenKeepsItsScale() throws {
        let image = try #require(DesktopComposer.compose(
            screens: retinaAndExternal(), selection: CGRect(x: 12, y: 0, width: 4, height: 4), annotations: []))
        #expect(image.width == 4)
        #expect(image.height == 4)
        #expect(pixel(image, 1, 1) == Self.blue)
    }

    @Test("Nét vẽ theo toạ độ bàn làm việc được dời về vùng chọn")
    func annotationsFollowSelection() throws {
        let screens = [
            DesktopScreenImage(image: solid(10, 10, 1, 1, 1), scale: 1, frame: CGRect(x: 0, y: 0, width: 10, height: 10)),
            DesktopScreenImage(image: solid(10, 10, 1, 1, 1), scale: 1, frame: CGRect(x: 10, y: 0, width: 10, height: 10)),
        ]
        // Ô chữ nhật đỏ dày bao quanh điểm (12, 5) — nằm trên màn phải.
        let mark = Annotation(tool: .rectangle, color: RGBAColor(red: 1, green: 0, blue: 0), width: .thick,
                              points: [CGPoint(x: 11, y: 4), CGPoint(x: 13, y: 6)])
        let image = try #require(DesktopComposer.compose(
            screens: screens, selection: CGRect(x: 5, y: 0, width: 10, height: 10), annotations: [mark]))
        #expect(pixel(image, 7, 5)[1] < 100) // (12, 5) trên bàn làm việc → (7, 5) trong ảnh: đỏ
        #expect(pixel(image, 1, 5) == [255, 255, 255, 255])
    }

    // MARK: - Annotation

    @Test("Dời nét giữ nguyên kiểu, chỉ dịch điểm")
    func annotationTranslated() {
        let a = Annotation(tool: .text, points: [CGPoint(x: 1, y: 2)], text: "Xin chào", number: 3)
        let moved = a.translated(by: CGVector(dx: 10, dy: -2))
        #expect(moved.points == [CGPoint(x: 11, y: 0)])
        #expect(moved.text == "Xin chào")
        #expect(moved.number == 3)
    }

    @Test("Làm mờ tràn ra ngoài ảnh nguồn không kéo giãn phần cắt được")
    func blurBeyondSourceIsNotStretched() {
        let ctx = makeContext(200, 100)
        ctx.translateBy(x: 0, y: 100)
        ctx.scaleBy(x: 1, y: -1)
        // Ảnh nguồn chỉ rộng 100: nửa phải vùng làm mờ (100…150) nằm ngoài.
        let blur = Annotation(tool: .blur, points: [CGPoint(x: 50, y: 0), CGPoint(x: 150, y: 100)])
        AnnotationRenderer.draw([blur], in: ctx, source: solid(100, 100, 1, 0, 0), sourceScale: 1)
        let image = ctx.makeImage()!
        #expect(pixel(image, 70, 50) == Self.red)
        #expect(pixel(image, 130, 50)[3] == 0)
    }
}
