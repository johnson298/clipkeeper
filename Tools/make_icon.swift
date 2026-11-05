import AppKit
import CoreGraphics

// Vẽ icon 1024x1024 cho Keeper: squircle xanh đậm + ba thẻ xếp chồng (video, ảnh, chữ).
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

// Ba thẻ xếp chồng lệch chéo — sau ra trước: video, ảnh, chữ (những thứ app giữ lại).
let cardSize = CGSize(width: 460, height: 330)
let cardRadius: CGFloat = 44

func card(_ origin: CGPoint, fill: CGColor, content: (CGRect) -> Void) {
    let rect = CGRect(origin: origin, size: cardSize)
    let path = CGPath(roundedRect: rect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0, 0, 0, 0.32))
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    content(rect)
    ctx.restoreGState()
}

// Video: nền than, nút play trắng + chấm đỏ đang quay ở dải trên còn lộ ra.
card(CGPoint(x: 380, y: 475), fill: color(0.12, 0.13, 0.17)) { r in
    let cy = r.maxY - 66
    let play = CGMutablePath()
    play.move(to: CGPoint(x: r.minX + 150, y: cy + 34))
    play.addLine(to: CGPoint(x: r.minX + 150, y: cy - 34))
    play.addLine(to: CGPoint(x: r.minX + 206, y: cy))
    play.closeSubpath()
    ctx.addPath(play)
    ctx.setFillColor(color(1, 1, 1, 0.92))
    ctx.fillPath()
    ctx.setFillColor(color(0.96, 0.27, 0.27))
    ctx.fillEllipse(in: CGRect(x: r.maxX - 120, y: cy - 22, width: 44, height: 44))
}

// Ảnh: trời hoàng hôn, mặt trời và dãy núi.
card(CGPoint(x: 290, y: 345), fill: color(1, 1, 1)) { r in
    let sky = CGGradient(colorsSpace: cs, colors: [color(0.99, 0.62, 0.36), color(0.96, 0.40, 0.52)] as CFArray,
                         locations: [0, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: r.midX, y: r.maxY), end: CGPoint(x: r.midX, y: r.minY), options: [])
    ctx.setFillColor(color(1, 0.93, 0.70))
    ctx.fillEllipse(in: CGRect(x: r.maxX - 150, y: r.maxY - 112, width: 64, height: 64))
    let hills = CGMutablePath()
    hills.move(to: CGPoint(x: r.minX, y: r.maxY - 150))
    hills.addLine(to: CGPoint(x: r.minX + 120, y: r.maxY - 70))
    hills.addLine(to: CGPoint(x: r.minX + 230, y: r.maxY - 160))
    hills.addLine(to: CGPoint(x: r.minX + 320, y: r.maxY - 100))
    hills.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 190))
    hills.addLine(to: CGPoint(x: r.maxX, y: r.minY))
    hills.addLine(to: CGPoint(x: r.minX, y: r.minY))
    hills.closeSubpath()
    ctx.addPath(hills)
    ctx.setFillColor(color(0.42, 0.20, 0.42))
    ctx.fillPath()
}

// Chữ: thẻ trắng với các dòng.
card(CGPoint(x: 200, y: 215), fill: color(0.98, 0.98, 0.97)) { r in
    let lines: [(CGFloat, CGFloat, CGColor)] = [
        (r.maxY - 90, 300, color(0.10, 0.16, 0.36, 0.85)),
        (r.maxY - 150, 240, color(0.10, 0.16, 0.36, 0.45)),
        (r.maxY - 210, 330, color(0.10, 0.16, 0.36, 0.45)),
        (r.maxY - 270, 200, color(0.13, 0.55, 0.62, 0.9)),
    ]
    for (y, width, c) in lines {
        ctx.addPath(CGPath(roundedRect: CGRect(x: r.minX + 56, y: y, width: width, height: 34),
                           cornerWidth: 17, cornerHeight: 17, transform: nil))
        ctx.setFillColor(c)
        ctx.fillPath()
    }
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
