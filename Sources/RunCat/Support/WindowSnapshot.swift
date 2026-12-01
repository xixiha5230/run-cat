import AppKit

/// 把窗口内容渲染成 PNG（只用图层渲染，不需要录屏权限）。
@MainActor
enum WindowSnapshot {
    static func save(window: NSWindow, to path: String) {
        guard let view = window.contentView else { return }
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }

        let scale = window.backingScaleFactor
        guard let context = CGContext(
            data: nil,
            width: Int(bounds.width * scale),
            height: Int(bounds.height * scale),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return }

        context.scaleBy(x: scale, y: scale)
        view.layer?.render(in: context)
        guard let cgImage = context.makeImage() else { return }

        let image = NSImage(cgImage: cgImage, size: bounds.size)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
