#!/usr/bin/env swift
import AppKit
import CoreText
import Foundation

// 生成内置橘猫皮肤包里的装饰素材（汗滴、花、Zzz）。
// 这些图形与 Cat Pet 版本的 Defs.tsx 一致；生成一次后作为普通 PNG 随包分发，
// 运行时不包含任何角色专属绘制代码。

let artScale: CGFloat = 4
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/PetSkins/orange", isDirectory: true)
let fx = root.appendingPathComponent("fx", isDirectory: true)
try FileManager.default.createDirectory(at: fx, withIntermediateDirectories: true)

func color(_ value: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: 1
    )
}

func drawImage(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
    let width = max(Int(ceil(size.width * scale)), 1)
    let height = max(Int(ceil(size.height * scale)), 1)
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.scaleBy(x: scale, y: scale)
    context.textMatrix = .identity
    context.interpolationQuality = .high
    draw(context)
    return context.makeImage()
}

func withShadow(
    _ context: CGContext,
    dy: CGFloat,
    blur: CGFloat,
    color shadow: NSColor,
    scale: CGFloat,
    draw: () -> Void
) {
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -dy * scale),
        blur: blur * scale,
        color: shadow.cgColor
    )
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    draw()
    context.endTransparencyLayer()
    context.restoreGState()
}

func write(_ image: CGImage?, to name: String) throws {
    guard let image else { throw NSError(domain: "gen", code: 1) }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "gen", code: 2)
    }
    try png.write(to: fx.appendingPathComponent(name))
    print("\(name) \(image.width)x\(image.height)")
}

// MARK: - 汗滴

func dropImage(width: CGFloat, pad: CGFloat) -> CGImage? {
    let height = width * 1.8
    let size = CGSize(width: width + pad * 2, height: height + pad * 2)
    return drawImage(size: size, scale: artScale) { context in
        withShadow(
            context,
            dy: 1,
            blur: 2, // CSS drop-shadow(0 1px 1px)：CG blur ≈ CSS×2
            color: NSColor(srgbRed: 30 / 255, green: 90 / 255, blue: 160 / 255, alpha: 0.35),
            scale: artScale
        ) {
            context.saveGState()
            context.translateBy(x: pad, y: pad + height)
            context.scaleBy(x: width / 10, y: -width / 10)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 5, y: 0))
            path.addCurve(
                to: CGPoint(x: 8.6, y: 10.2),
                control1: CGPoint(x: 5.6, y: 3),
                control2: CGPoint(x: 7.2, y: 7)
            )
            let center = CGPoint(x: 5, y: 10.2 + sqrt(4.3 * 4.3 - 3.6 * 3.6))
            let start = atan2(10.2 - center.y, 8.6 - center.x)
            let end = atan2(10.2 - center.y, 1.4 - center.x) + 2 * .pi
            path.addArc(center: center, radius: 4.3, startAngle: start, endAngle: end, clockwise: false)
            path.addCurve(
                to: CGPoint(x: 5, y: 0),
                control1: CGPoint(x: 2.8, y: 7),
                control2: CGPoint(x: 4.4, y: 3)
            )
            path.closeSubpath()

            context.saveGState()
            context.addPath(path)
            context.clip()
            let box = path.boundingBox
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [color(0xE6F7FF).cgColor, color(0x93D5FF).cgColor, color(0x3A9BE8).cgColor] as CFArray,
                locations: [0, 0.45, 1]
            )!
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: box.minY),
                end: CGPoint(x: 0, y: box.maxY),
                options: []
            )
            context.restoreGState()

            context.addPath(path)
            context.setStrokeColor(color(0x2D86D1).cgColor)
            context.setLineWidth(0.5)
            context.strokePath()

            context.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
            context.fillEllipse(in: CGRect(x: 3.6 - 0.9, y: 12 - 1.9, width: 1.8, height: 3.8))
            context.restoreGState()
        }
    }
}

// MARK: - 花

func flowerImage(size: CGFloat, pad: CGFloat, petal: UInt32) -> CGImage? {
    let canvas = CGSize(width: size + pad * 2, height: size + pad * 2)
    return drawImage(size: canvas, scale: artScale) { context in
        withShadow(
            context,
            dy: 1,
            blur: 2, // CSS drop-shadow(0 1px 1px)：CG blur ≈ CSS×2
            color: NSColor.black.withAlphaComponent(0.18),
            scale: artScale
        ) {
            context.saveGState()
            context.translateBy(x: pad, y: pad + size)
            context.scaleBy(x: size / 20, y: -size / 20)
            context.setLineWidth(0.6)
            for index in 0..<5 {
                context.saveGState()
                context.translateBy(x: 10, y: 10)
                context.rotate(by: CGFloat(index) * 72 * .pi / 180)
                context.translateBy(x: -10, y: -10)
                let rect = CGRect(x: 10 - 3.6, y: 5 - 4.6, width: 7.2, height: 9.2)
                context.setFillColor(color(petal).cgColor)
                context.fillEllipse(in: rect)
                context.setStrokeColor(NSColor.white.cgColor)
                context.strokeEllipse(in: rect)
                context.restoreGState()
            }
            let core = CGRect(x: 7, y: 7, width: 6, height: 6)
            context.setFillColor(color(0xFFE066).cgColor)
            context.fillEllipse(in: core)
            context.setStrokeColor(color(0xF4A62A).cgColor)
            context.strokeEllipse(in: core)
            context.setFillColor(NSColor.white.withAlphaComponent(0.8).cgColor)
            context.fillEllipse(in: CGRect(x: 8.1, y: 8.1, width: 1.8, height: 1.8))
            context.restoreGState()
        }
    }
}

// MARK: - Zzz

func zeeFont(size: CGFloat) -> NSFont {
    NSFont(name: "ChalkboardSE-Bold", size: size)
        ?? NSFont.systemFont(ofSize: size, weight: .heavy)
}

func zeeImage(letter: String, font: NSFont, fill: UInt32, box: CGSize, pad: CGFloat) -> CGImage? {
    let canvas = CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [.font: font]))
    let baseline = pad - font.descender + font.leading / 2
    return drawImage(size: canvas, scale: artScale) { context in
        withShadow(
            context,
            dy: 2,
            blur: 8, // CSS text-shadow(0 2px 4px)：CG blur ≈ CSS×2
            color: NSColor(srgbRed: 70 / 255, green: 80 / 255, blue: 160 / 255, alpha: 0.25),
            scale: artScale
        ) {
            context.textPosition = CGPoint(x: pad, y: baseline)
            context.setTextDrawingMode(.stroke)
            context.setLineWidth(1.5)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.white.cgColor)
            CTLineDraw(line, context)
            context.textPosition = CGPoint(x: pad, y: baseline)
            context.setTextDrawingMode(.fill)
            let filled = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [
                .font: font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(fill).cgColor
            ]))
            CTLineDraw(filled, context)
        }
    }
}

// MARK: - 输出

try write(dropImage(width: 9, pad: 3), to: "sweat-9.png")
try write(dropImage(width: 6, pad: 3), to: "sweat-6.png")
try write(dropImage(width: 5, pad: 3), to: "sweat-5.png")

let flowerSpecs: [(CGFloat, UInt32)] = [
    (18, 0xFF8FB1), (15, 0xFFD447), (13, 0xC7A6FF),
    (16, 0xFF9F7A), (12, 0xFFB3C9), (14, 0x8FD18F)
]
for (index, spec) in flowerSpecs.enumerated() {
    try write(flowerImage(size: spec.0, pad: 3, petal: spec.1), to: "flower-\(index).png")
}

let zeeSpecs: [(String, CGFloat, UInt32)] = [
    ("z", 16, 0x8B9CF0), ("z", 21, 0xA48BF0), ("Z", 27, 0x7FB2F5)
]
for (index, spec) in zeeSpecs.enumerated() {
    let font = zeeFont(size: spec.1)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: spec.0, attributes: [.font: font]))
    let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    let height = ceil(font.ascender - font.descender + font.leading)
    let pad: CGFloat = 8
    print("zee-\(index) box=\(width)x\(height) canvas=\(ceil(width) + pad * 2)x\(ceil(height) + pad * 2)")
    try write(
        zeeImage(
            letter: spec.0,
            font: font,
            fill: spec.2,
            box: CGSize(width: ceil(width), height: height),
            pad: pad
        ),
        to: "zee-\(index).png"
    )
}
