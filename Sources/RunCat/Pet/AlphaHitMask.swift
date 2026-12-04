import AppKit
import CoreGraphics

/// 桌宠窗口的像素级点击命中蒙版。
///
/// 窗口本身仍是矩形，透明区域靠 `NSWindow.ignoresMouseEvents` 放行；
/// 这里把当前显示的位图降采样成 96px 的 alpha 蒙版，判断指针是否真的落在画面内。
/// 蒙版只在图片对象首次出现时生成，命中测试本身只是一次数组取样。
final class AlphaHitMask {
    static let maxDimension = 96
    let width: Int
    let height: Int
    private let alpha: [UInt8]

    init?(image: CGImage) {
        let srcW = max(image.width, 1)
        let srcH = max(image.height, 1)
        let ratio = min(1, CGFloat(Self.maxDimension) / CGFloat(max(srcW, srcH)))
        let w = max(Int((CGFloat(srcW) * ratio).rounded()), 1)
        let h = max(Int((CGFloat(srcH) * ratio).rounded()), 1)
        var buffer = [UInt8](repeating: 0, count: w * h)
        let created = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard created else { return nil }
        self.width = w
        self.height = h
        self.alpha = buffer
    }

    /// `u` / `v` 为图层内归一化坐标，`v = 0` 在底部（与 CALayer 一致）。
    func contains(u: CGFloat, v: CGFloat, threshold: UInt8 = 90) -> Bool {
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return false }
        let x = min(width - 1, max(0, Int(u * CGFloat(width))))
        let y = min(height - 1, max(0, Int((1 - v) * CGFloat(height))))
        return alpha[y * width + x] >= threshold
    }
}

enum AlphaHitMaskCache {
    nonisolated(unsafe) private static var entries: [ObjectIdentifier: (image: CGImage, mask: AlphaHitMask)] = [:]

    static func mask(for image: CGImage) -> AlphaHitMask? {
        let key = ObjectIdentifier(image)
        if let entry = entries[key], entry.image === image {
            return entry.mask
        }
        guard let mask = AlphaHitMask(image: image) else { return nil }
        if entries.count >= 24 {
            entries.removeAll(keepingCapacity: true)
        }
        entries[key] = (image, mask)
        return mask
    }
}

extension CALayer {
    /// `contents` 里是 CGImage 时取出；其他类型（例如 nil / NSImage）返回 nil。
    var cgImageContents: CGImage? {
        guard let contents else { return nil }
        guard CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }
}

/// 带 presentation 值的图层坐标换算。
///
/// `CALayer.convert(_:from:)` 用的是模型值；桌宠在 hop / tilt / breathe 时
/// 画面已经偏移，命中区域必须跟着当前动画帧走，否则点不到猫。
enum LayerHitTesting {
    static func convert(_ point: CGPoint, from ancestor: CALayer, to layer: CALayer) -> CGPoint? {
        var chain: [CALayer] = []
        var cursor: CALayer? = layer
        while let current = cursor, current !== ancestor {
            chain.append(current)
            cursor = current.superlayer
        }
        guard cursor === ancestor else { return nil }

        var result = point
        for child in chain.reversed() {
            let presentation = child.presentation() ?? child
            let transform = presentation.transform
            let inverse = CATransform3DInvert(transform)
            let offsetX = result.x - presentation.position.x
            let offsetY = result.y - presentation.position.y
            let localX = inverse.m11 * offsetX + inverse.m21 * offsetY + inverse.m41
            let localY = inverse.m12 * offsetX + inverse.m22 * offsetY + inverse.m42
            let anchor = CGPoint(
                x: presentation.bounds.origin.x + presentation.anchorPoint.x * presentation.bounds.width,
                y: presentation.bounds.origin.y + presentation.anchorPoint.y * presentation.bounds.height
            )
            result = CGPoint(x: localX + anchor.x, y: localY + anchor.y)
        }
        return result
    }
}
