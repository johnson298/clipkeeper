import AppKit
import CoreGraphics

// Vẽ icon 1024x1024 cho ClipKeeper: squircle xanh đậm + bìa kẹp giấy với các dòng chữ.
// Dùng: swift Tools/make_icon.swift <đường-dẫn-png-output>

let side = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    FileHandle.standardError.write(Data("Không tạo được CGContext\n".utf8))
    exit(1)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

let full = CGRect(x: 0, y: 0, width: side, height: side)
let body = full.insetBy(dx: 64, dy: 64)
let squircle = CGPath(roundedRect: body, cornerWidth: 200, cornerHeight: 200, transform: nil)

// Nền gradient xanh mòng két → chàm.
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [
    color(0.13, 0.55, 0.62), color(0.10, 0.16, 0.36),
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
ctx.restoreGState()

// Tấm giấy phía sau (lệch) tạo chiều sâu "lịch sử".
let backSheet = CGRect(x: 330, y: 230, width: 420, height: 520)
ctx.saveGState()
ctx.translateBy(x: backSheet.midX, y: backSheet.midY)
ctx.rotate(by: -0.12)
ctx.translateBy(x: -backSheet.midX, y: -backSheet.midY)
ctx.addPath(CGPath(roundedRect: backSheet, cornerWidth: 40, cornerHeight: 40, transform: nil))
ctx.setFillColor(color(1, 1, 1, 0.28))
ctx.fillPath()
ctx.restoreGState()

// Bìa kẹp.
let board = CGRect(x: 272, y: 200, width: 480, height: 580)
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: color(0, 0, 0, 0.35))
ctx.addPath(CGPath(roundedRect: board, cornerWidth: 48, cornerHeight: 48, transform: nil))
ctx.setFillColor(color(0.98, 0.98, 0.97))
ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

// Kẹp phía trên.
let clip = CGRect(x: 412, y: 730, width: 200, height: 96)
ctx.addPath(CGPath(roundedRect: clip, cornerWidth: 30, cornerHeight: 30, transform: nil))
ctx.setFillColor(color(0.98, 0.70, 0.22))
ctx.fillPath()
ctx.setFillColor(color(0.10, 0.16, 0.36))
ctx.fillEllipse(in: CGRect(x: 490, y: 770, width: 44, height: 30))

// Các dòng "chữ".
let lines: [(CGFloat, CGFloat, CGColor)] = [
    (620, 340, color(0.10, 0.16, 0.36, 0.85)),
    (540, 280, color(0.10, 0.16, 0.36, 0.45)),
    (460, 320, color(0.10, 0.16, 0.36, 0.45)),
    (380, 220, color(0.13, 0.55, 0.62, 0.9)),
]
for (y, width, c) in lines {
    ctx.addPath(CGPath(roundedRect: CGRect(x: 342, y: y, width: width, height: 36), cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.setFillColor(c)
    ctx.fillPath()
}

guard let image = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
do {
    try png.write(to: URL(fileURLWithPath: outPath))
} catch {
    FileHandle.standardError.write(Data("Không ghi được PNG: \(error)\n".utf8))
    exit(1)
}
