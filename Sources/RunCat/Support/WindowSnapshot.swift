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
        if let root = view.layer {
            // `render(in:)` 不按 zPosition 排序，也不能可靠地反映动画中的子图层，
            // 这里按 presentation 树逐层合成，得到和屏幕一致的画面。
            draw(root, in: context, opacity: 1)
        }
        guard let cgImage = context.makeImage() else { return }

        let image = NSImage(cgImage: cgImage, size: bounds.size)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }

    private static func draw(_ model: CALayer, in context: CGContext, opacity: CGFloat) {
        let layer = model.presentation() ?? model
        guard !layer.isHidden else { return }
        let alpha = opacity * CGFloat(layer.opacity)
        guard alpha > 0.001 else { return }
        context.saveGState()
        if model.superlayer != nil {
            let bounds = layer.bounds
            context.translateBy(x: layer.position.x, y: layer.position.y)
            context.concatenate(CATransform3DGetAffineTransform(layer.transform))
            context.translateBy(
                x: -bounds.width * layer.anchorPoint.x - bounds.minX,
                y: -bounds.height * layer.anchorPoint.y - bounds.minY
            )
        }
        let bounds = layer.bounds
        if let color = layer.backgroundColor {
            context.setAlpha(alpha)
            context.setFillColor(color)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius, transform: nil))
            context.fillPath()
        }
        if let raw = layer.contents, CFGetTypeID(raw as CFTypeRef) == CGImage.typeID {
            let image = raw as! CGImage
            context.setAlpha(alpha)
            let rect = layer.contentsRect
            if rect == CGRect(x: 0, y: 0, width: 1, height: 1) {
                context.draw(image, in: bounds)
            } else if let cropped = image.cropping(to: CGRect(
                x: rect.minX * CGFloat(image.width),
                y: (1 - rect.maxY) * CGFloat(image.height),
                width: rect.width * CGFloat(image.width),
                height: rect.height * CGFloat(image.height)
            )) {
                context.draw(cropped, in: bounds)
            }
        } else if layer is CAShapeLayer || layer is CAGradientLayer || layer is CATextLayer {
            // render(in:) 自己会乘上该图层的 opacity，这里只给父级累计的透明度。
            context.setAlpha(opacity)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            layer.render(in: context)
            context.endTransparencyLayer()
        }
        let children = (model.sublayers ?? []).enumerated().sorted {
            $0.element.zPosition == $1.element.zPosition ? $0.offset < $1.offset : $0.element.zPosition < $1.element.zPosition
        }
        for (_, child) in children {
            draw(child, in: context, opacity: alpha)
        }
        context.restoreGState()
    }
}
