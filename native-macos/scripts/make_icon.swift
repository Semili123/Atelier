#!/usr/bin/env swift
// 生成「灯下 / Fablewick」应用图标：深靛夜色底座 + 灯焰、书页与灯弧。
// 用法：swift scripts/make_icon.swift <输出目录>
import AppKit
import CoreGraphics

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let iconsetURL = outDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func drawIcon(in size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    let scale = size / 1024.0
    ctx.cgContext.scaleBy(x: scale, y: scale)
    ctx.cgContext.setAllowsAntialiasing(true)
    ctx.cgContext.setShouldAntialias(true)

    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // 外投影
    ctx.cgContext.saveGState()
    ctx.cgContext.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: rgb(0x05080D, 0.42).cgColor)
    ctx.cgContext.addPath(tilePath)
    ctx.cgContext.setFillColor(rgb(0x111822).cgColor)
    ctx.cgContext.fillPath()
    ctx.cgContext.restoreGState()

    // 底座渐变
    ctx.cgContext.saveGState()
    ctx.cgContext.addPath(tilePath)
    ctx.cgContext.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    let bgColors = [rgb(0x31485E).cgColor, rgb(0x1C2B3C).cgColor, rgb(0x0E151F).cgColor] as CFArray
    let bgGrad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0, 0.52, 1])!
    ctx.cgContext.drawLinearGradient(bgGrad, start: CGPoint(x: 190, y: 930), end: CGPoint(x: 850, y: 90), options: [])

    // 中央暖光晕
    let glowColors = [rgb(0xFFB45F, 0.34).cgColor, rgb(0xF08A3C, 0.12).cgColor, rgb(0xF08A3C, 0.0).cgColor] as CFArray
    let glowGrad = CGGradient(colorsSpace: space, colors: glowColors, locations: [0, 0.55, 1])!
    ctx.cgContext.drawRadialGradient(glowGrad, startCenter: CGPoint(x: 530, y: 565), startRadius: 0,
                                     endCenter: CGPoint(x: 512, y: 520), endRadius: 360, options: [])

    // 灯弧（像一顶小灯罩 / 夜灯提环）
    ctx.cgContext.saveGState()
    ctx.cgContext.setLineCap(.round)
    ctx.cgContext.setLineWidth(13)
    ctx.cgContext.setStrokeColor(rgb(0xF6DCAE, 0.46).cgColor)
    let arc = CGMutablePath()
    arc.move(to: CGPoint(x: 320, y: 470))
    arc.addCurve(to: CGPoint(x: 512, y: 742), control1: CGPoint(x: 322, y: 640), control2: CGPoint(x: 405, y: 742))
    arc.addCurve(to: CGPoint(x: 704, y: 470), control1: CGPoint(x: 619, y: 742), control2: CGPoint(x: 702, y: 640))
    ctx.cgContext.addPath(arc)
    ctx.cgContext.strokePath()
    ctx.cgContext.restoreGState()

    // 细碎火星
    for (px, py, r, a) in [(712.0, 632.0, 9.0, 0.72), (758.0, 566.0, 5.5, 0.5), (300.0, 612.0, 6.5, 0.45), (372.0, 694.0, 4.5, 0.4)] {
        ctx.cgContext.setFillColor(rgb(0xFFD28A, a).cgColor)
        ctx.cgContext.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
    }

    // 灯焰外轮廓
    let flame = CGMutablePath()
    flame.move(to: CGPoint(x: 524, y: 728))
    flame.addCurve(to: CGPoint(x: 632, y: 482), control1: CGPoint(x: 608, y: 626), control2: CGPoint(x: 664, y: 540))
    flame.addCurve(to: CGPoint(x: 512, y: 388), control1: CGPoint(x: 610, y: 412), control2: CGPoint(x: 558, y: 388))
    flame.addCurve(to: CGPoint(x: 392, y: 486), control1: CGPoint(x: 462, y: 388), control2: CGPoint(x: 410, y: 414))
    flame.addCurve(to: CGPoint(x: 508, y: 710), control1: CGPoint(x: 374, y: 566), control2: CGPoint(x: 452, y: 648))
    flame.addCurve(to: CGPoint(x: 524, y: 728), control1: CGPoint(x: 510, y: 720), control2: CGPoint(x: 516, y: 728))
    flame.closeSubpath()

    ctx.cgContext.saveGState()
    ctx.cgContext.setShadow(offset: CGSize(width: 0, height: -8), blur: 34, color: rgb(0xFF9F45, 0.55).cgColor)
    ctx.cgContext.addPath(flame)
    ctx.cgContext.clip()
    let flameColors = [rgb(0xFFE8B4).cgColor, rgb(0xFFBE6A).cgColor, rgb(0xEE8538).cgColor] as CFArray
    let flameGrad = CGGradient(colorsSpace: space, colors: flameColors, locations: [0, 0.55, 1])!
    ctx.cgContext.drawLinearGradient(flameGrad, start: CGPoint(x: 530, y: 730), end: CGPoint(x: 500, y: 390), options: [])
    ctx.cgContext.restoreGState()

    // 内焰
    let core = CGMutablePath()
    core.move(to: CGPoint(x: 518, y: 602))
    core.addCurve(to: CGPoint(x: 560, y: 486), control1: CGPoint(x: 548, y: 566), control2: CGPoint(x: 572, y: 526))
    core.addCurve(to: CGPoint(x: 512, y: 436), control1: CGPoint(x: 552, y: 452), control2: CGPoint(x: 534, y: 436))
    core.addCurve(to: CGPoint(x: 464, y: 490), control1: CGPoint(x: 488, y: 436), control2: CGPoint(x: 470, y: 452))
    core.addCurve(to: CGPoint(x: 512, y: 592), control1: CGPoint(x: 452, y: 536), control2: CGPoint(x: 486, y: 566))
    core.addCurve(to: CGPoint(x: 518, y: 602), control1: CGPoint(x: 516, y: 598), control2: CGPoint(x: 518, y: 600))
    core.closeSubpath()
    ctx.cgContext.addPath(core)
    ctx.cgContext.setFillColor(rgb(0xFFF6DC, 0.96).cgColor)
    ctx.cgContext.fillPath()

    // 灯芯
    ctx.cgContext.setLineCap(.round)
    ctx.cgContext.setLineWidth(12)
    ctx.cgContext.setStrokeColor(rgb(0x392415).cgColor)
    ctx.cgContext.move(to: CGPoint(x: 512, y: 384))
    ctx.cgContext.addLine(to: CGPoint(x: 514, y: 430))
    ctx.cgContext.strokePath()

    // 打开的书
    func pagePath(mirrored: Bool) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 512, y: 232))
        p.addCurve(to: CGPoint(x: 286, y: 262), control1: CGPoint(x: 438, y: 186), control2: CGPoint(x: 342, y: 208))
        p.addLine(to: CGPoint(x: 286, y: 393))
        p.addCurve(to: CGPoint(x: 512, y: 386), control1: CGPoint(x: 358, y: 352), control2: CGPoint(x: 444, y: 352))
        p.closeSubpath()
        if !mirrored { return p }
        var t = CGAffineTransform(translationX: 1024, y: 0).scaledBy(x: -1, y: 1)
        return p.copy(using: &t) ?? p
    }

    ctx.cgContext.saveGState()
    ctx.cgContext.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: rgb(0x05080D, 0.35).cgColor)
    for (mirrored, color) in [(false, rgb(0xF8EEDC)), (true, rgb(0xEAD8BC))] {
        ctx.cgContext.addPath(pagePath(mirrored: mirrored))
        ctx.cgContext.setFillColor(color.cgColor)
        ctx.cgContext.fillPath()
    }
    ctx.cgContext.restoreGState()

    // 书页折痕与页边
    ctx.cgContext.setLineWidth(5)
    ctx.cgContext.setStrokeColor(rgb(0x8B6A45, 0.38).cgColor)
    ctx.cgContext.move(to: CGPoint(x: 512, y: 240))
    ctx.cgContext.addLine(to: CGPoint(x: 512, y: 384))
    ctx.cgContext.strokePath()
    ctx.cgContext.setLineWidth(4)
    ctx.cgContext.setStrokeColor(rgb(0xFFF8EA, 0.65).cgColor)
    for (x1, y1, x2, y2) in [(340.0, 300.0, 448.0, 280.0), (576.0, 280.0, 684.0, 300.0), (340.0, 334.0, 448.0, 314.0), (576.0, 314.0, 684.0, 334.0)] {
        ctx.cgContext.move(to: CGPoint(x: x1, y: y1))
        ctx.cgContext.addLine(to: CGPoint(x: x2, y: y2))
        ctx.cgContext.strokePath()
    }

    // 底座内描边与顶部高光
    ctx.cgContext.restoreGState()
    ctx.cgContext.saveGState()
    ctx.cgContext.addPath(tilePath)
    ctx.cgContext.setLineWidth(5)
    ctx.cgContext.setStrokeColor(rgb(0xFFFFFF, 0.16).cgColor)
    ctx.cgContext.strokePath()
    ctx.cgContext.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let master = drawIcon(in: 1024)
let masterData = master.representation(using: .png, properties: [:])!
try masterData.write(to: outDir.appendingPathComponent("AppIcon-1024.png"))

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in sizes {
    let rep = drawIcon(in: CGFloat(px))
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: iconsetURL.appendingPathComponent(name))
}
print("icon written: \(outDir.path)")