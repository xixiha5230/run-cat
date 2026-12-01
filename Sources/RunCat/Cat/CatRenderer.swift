import AppKit

enum CatStyle: String, CaseIterable, Identifiable {
    case classic
    case chubby
    case cheetah
    case kitten

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "经典"
        case .chubby: return "胖橘"
        case .cheetah: return "猎豹"
        case .kitten: return "奶猫"
        }
    }

    var subtitle: String {
        switch self {
        case .classic: return "原版风格的剪影跑猫，标准奔跑步态"
        case .chubby: return "圆滚滚的胖猫，小短腿一颠一颠"
        case .cheetah: return "修长身形、长尾巴，全力冲刺"
        case .kitten: return "大脑袋小身子，尾巴高高翘起"
        }
    }

    /// 兼容旧版本存储的风格名
    init?(storedValue: String) {
        switch storedValue {
        case "minimalist": self = .chubby
        case "sprinter": self = .cheetah
        default: self.init(rawValue: storedValue)
        }
    }
}

enum CatRenderer {
    /// 设计坐标系：34 x 26，脚踩在 y = 3.6 的地面上
    static let designSize = CGSize(width: 34, height: 26)
    /// 所有风格、所有帧的实际可见范围（含爪子与耳尖），输出图像只裁这一块，
    /// 让猫在给定高度里尽量占满，不留空白边距。
    static let contentRect = CGRect(x: -1.0, y: 2.0, width: 30.2, height: 19.4)
    fileprivate static let groundY: CGFloat = 3.7

    static func images(
        style: CatStyle,
        height: CGFloat,
        frames: Int = 8,
        color: NSColor = .black,
        template: Bool = true,
        pixelScale: CGFloat = 3
    ) -> [NSImage] {
        (0..<max(frames, 1)).map { frame in
            image(
                style: style,
                frame: frame,
                frameCount: frames,
                height: height,
                color: color,
                template: template,
                pixelScale: pixelScale
            )
        }
    }

    static func image(
        style: CatStyle,
        frame: Int,
        frameCount: Int,
        height: CGFloat,
        color: NSColor = .black,
        template: Bool = true,
        pixelScale: CGFloat = 3
    ) -> NSImage {
        let scale = height / contentRect.height
        let size = NSSize(width: (contentRect.width * scale).rounded(.up), height: height)
        let renderScale = max(pixelScale, 1)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * renderScale),
            pixelsHigh: Int(size.height * renderScale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            let cg = context.cgContext
            // NSGraphicsContext(bitmapImageRep:) 已按 rep.size 建立点→像素缩放，
            // 这里只需要把设计坐标缩放到目标高度。
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: -contentRect.minX, y: -contentRect.minY)
            cg.setAllowsAntialiasing(true)
            cg.setShouldAntialias(true)
            draw(style: style, frame: frame, frameCount: frameCount, in: cg, color: color)
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = template
        return image
    }

    // MARK: - 绘制

    static func draw(
        style: CatStyle,
        frame: Int,
        frameCount: Int,
        in ctx: CGContext,
        color: NSColor
    ) {
        let phase = Double(frame) / Double(max(frameCount, 1)) * 2 * .pi
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)

        drawRunner(style.spec, phase: phase, in: ctx)
    }

    // MARK: - 基础图形

    fileprivate static func fill(_ ctx: CGContext, path: CGPath) {
        ctx.addPath(path)
        ctx.fillPath()
    }

    fileprivate static func stroke(_ ctx: CGContext, path: CGPath, width: CGFloat) {
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
    }

    fileprivate static func fillEllipse(_ ctx: CGContext, center: CGPoint, radius: CGFloat) {
        ctx.fillEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
    }

    fileprivate static func punchEye(_ ctx: CGContext, center: CGPoint, radius: CGFloat) {
        ctx.setBlendMode(.clear)
        fillEllipse(ctx, center: center, radius: radius)
        ctx.setBlendMode(.normal)
    }
}

/// 每只猫的体型参数（设计坐标 34 x 26，面朝右）
private struct CatSpec {
    var hipX: CGFloat
    var shoulderX: CGFloat
    var thickness: CGFloat        // 身体粗细
    var chest: CGFloat            // 胸腔额外半径
    var headRadius: CGFloat
    var headOffset: CGPoint       // 头相对肩部
    var earSize: CGFloat
    var upperLeg: CGFloat
    var lowerLeg: CGFloat
    var legWidth: CGFloat
    var stride: CGFloat           // 步幅
    var lift: CGFloat             // 抬脚高度
    var stretch: CGFloat          // 伸展时身体拉长比例
    var arch: CGFloat             // 收腿时弓背幅度
    var bob: CGFloat              // 身体起伏
    var tail: TailSpec
}

private struct TailSpec {
    var length: CGFloat
    var angle: CGFloat            // 弧度，从水平向后算起，正值向上
    var curl: CGFloat             // 末端卷曲
    var width: CGFloat
    var swing: CGFloat
}

private extension CatStyle {
    var spec: CatSpec {
        switch self {
        case .classic:
            return CatSpec(
                hipX: 10.0, shoulderX: 20.0, thickness: 5.6, chest: 0.6,
                headRadius: 3.5, headOffset: CGPoint(x: 3.2, y: 3.0), earSize: 2.6,
                upperLeg: 4.1, lowerLeg: 4.3, legWidth: 2.1,
                stride: 4.2, lift: 2.2, stretch: 0.10, arch: 1.8, bob: 0.9,
                tail: TailSpec(length: 8.5, angle: 0.55, curl: 0.9, width: 1.9, swing: 0.35)
            )
        case .chubby:
            return CatSpec(
                hipX: 11.0, shoulderX: 19.0, thickness: 8.4, chest: 0.4,
                headRadius: 4.0, headOffset: CGPoint(x: 3.4, y: 2.8), earSize: 2.5,
                upperLeg: 2.9, lowerLeg: 3.0, legWidth: 2.6,
                stride: 3.0, lift: 1.6, stretch: 0.06, arch: 1.0, bob: 1.1,
                tail: TailSpec(length: 5.0, angle: 0.75, curl: 0.5, width: 2.4, swing: 0.4)
            )
        case .cheetah:
            return CatSpec(
                hipX: 8.6, shoulderX: 21.0, thickness: 4.4, chest: 0.9,
                headRadius: 2.9, headOffset: CGPoint(x: 3.0, y: 2.0), earSize: 1.9,
                upperLeg: 4.8, lowerLeg: 5.0, legWidth: 1.7,
                stride: 5.4, lift: 2.4, stretch: 0.14, arch: 2.6, bob: 0.7,
                tail: TailSpec(length: 9.5, angle: 0.08, curl: 1.3, width: 1.5, swing: 0.25)
            )
        case .kitten:
            return CatSpec(
                hipX: 11.4, shoulderX: 18.6, thickness: 5.4, chest: 0.3,
                headRadius: 4.6, headOffset: CGPoint(x: 3.6, y: 3.6), earSize: 3.0,
                upperLeg: 2.9, lowerLeg: 3.0, legWidth: 2.0,
                stride: 3.0, lift: 1.8, stretch: 0.08, arch: 1.2, bob: 1.0,
                tail: TailSpec(length: 7.0, angle: 1.35, curl: -0.6, width: 1.8, swing: 0.3)
            )
        }
    }
}

extension CatRenderer {
    /// 通用的奔跑剪影：脊柱 + 胸腔 + 头 + 四条两段式的腿 + 渐细的尾巴。
    /// phase 0 = 完全伸展（腾空），π = 完全收拢（弓背）。
    fileprivate static func drawRunner(_ s: CatSpec, phase: Double, in ctx: CGContext) {
        let ground = groundY
        let e = CGFloat(cos(phase))                 // 1 伸展，-1 收拢
        let gather = (1 - e) / 2                    // 0…1
        let spineY = ground + (s.upperLeg + s.lowerLeg) * 0.84 + s.thickness * 0.18
        let bob = s.bob * e

        let length = s.shoulderX - s.hipX
        let half = length * (1 + s.stretch * e) / 2
        let midX = (s.hipX + s.shoulderX) / 2
        let hip = CGPoint(x: midX - half, y: spineY + bob - gather * 0.4)
        // 伸展时前身抬起，收拢时前身压低
        let shoulder = CGPoint(x: midX + half, y: spineY + bob + e * 0.6)

        // 腿：远侧腿先画，相位稍有错开形成「四拍」
        struct Leg { var front: Bool; var offset: Double; var dx: CGFloat }
        let legs = [
            Leg(front: false, offset: 0.55, dx: 0.9),
            Leg(front: true, offset: 0.55, dx: -0.9),
            Leg(front: false, offset: 0, dx: 0),
            Leg(front: true, offset: 0, dx: 0)
        ]
        for leg in legs {
            let t = phase + leg.offset
            let reach = CGFloat(cos(t))
            let anchor0 = leg.front ? shoulder : hip
            let anchor = CGPoint(x: anchor0.x + leg.dx, y: anchor0.y - s.thickness * 0.15)
            let along: CGFloat = leg.front ? reach : -reach
            // 摆动（向前移动）时抬脚
            let swing = leg.front ? max(0, -CGFloat(sin(t))) : max(0, CGFloat(sin(t)))
            var foot = CGPoint(
                x: anchor.x + along * s.stride + (leg.front ? 0.4 : -0.2),
                y: ground + swing * s.lift + max(0, e) * 0.3
            )
            // 伸展腾空时前腿前伸、后腿后蹬，脚抬离地面
            if leg.front { foot.y += max(0, reach) * s.lift * 0.5 }
            else { foot.y += max(0, reach) * s.lift * 0.35 }
            drawLeg(ctx, from: anchor, to: foot, upper: s.upperLeg, lower: s.lowerLeg,
                    width: s.legWidth, bendBack: true, thigh: leg.front ? 0.2 : 0.9)
        }

        // 尾巴
        let tailSwing = CGFloat(sin(phase + 0.8)) * s.tail.swing
        let a = s.tail.angle + tailSwing
        let root = CGPoint(x: hip.x - s.thickness * 0.25, y: hip.y + s.thickness * 0.2)
        let dir = CGPoint(x: -cos(a), y: sin(a))
        let normal = CGPoint(x: -dir.y, y: dir.x)   // 向上一侧
        let L = s.tail.length
        let c1 = CGPoint(x: root.x + dir.x * L * 0.4, y: root.y + dir.y * L * 0.4)
        let curlBend = s.tail.curl + CGFloat(sin(phase + 1.6)) * 0.35
        let tip = CGPoint(
            x: root.x + dir.x * L + normal.x * curlBend * L * 0.25,
            y: root.y + dir.y * L + normal.y * curlBend * L * 0.25
        )
        let c2 = CGPoint(
            x: root.x + dir.x * L * 0.85 - normal.x * curlBend * 0.6,
            y: root.y + dir.y * L * 0.85 - normal.y * curlBend * 0.6
        )
        drawTapered(ctx, p0: root, c1: c1, c2: c2, p3: tip,
                    startWidth: s.tail.width * 1.25, endWidth: s.tail.width * 0.75)

        // 身体：粗线条脊柱，收拢时弓背
        let archY = s.arch * gather
        let spine = CGMutablePath()
        spine.move(to: hip)
        spine.addCurve(
            to: shoulder,
            control1: CGPoint(x: hip.x + length * 0.3, y: hip.y + archY),
            control2: CGPoint(x: shoulder.x - length * 0.3, y: shoulder.y + archY * 0.6)
        )
        stroke(ctx, path: spine, width: s.thickness)
        // 臀部、胸腔
        fillEllipse(ctx, center: CGPoint(x: hip.x + 0.3, y: hip.y + 0.1), radius: s.thickness * 0.52)
        fillEllipse(ctx, center: CGPoint(x: shoulder.x - 0.2, y: shoulder.y - 0.2),
                    radius: s.thickness * 0.5 + s.chest)

        // 脖子 + 头
        let headBob = bob * 0.4 + CGFloat(sin(phase - 0.6)) * 0.25
        let head = CGPoint(x: shoulder.x + s.headOffset.x, y: shoulder.y + s.headOffset.y + headBob)
        let neck = CGMutablePath()
        neck.move(to: CGPoint(x: shoulder.x - 0.6, y: shoulder.y + 0.2))
        neck.addLine(to: CGPoint(x: head.x - s.headRadius * 0.35, y: head.y - s.headRadius * 0.2))
        stroke(ctx, path: neck, width: min(s.thickness, s.headRadius * 1.5))

        let r = s.headRadius
        ctx.fillEllipse(in: CGRect(x: head.x - r * 1.05, y: head.y - r * 0.9, width: r * 2.1, height: r * 1.8))
        // 鼻吻
        ctx.fillEllipse(in: CGRect(x: head.x + r * 0.35, y: head.y - r * 0.75, width: r * 0.95, height: r * 0.95))

        // 耳朵
        let ear = s.earSize
        let back = CGMutablePath()
        back.move(to: CGPoint(x: head.x - r * 0.95, y: head.y + r * 0.25))
        back.addLine(to: CGPoint(x: head.x - r * 0.75, y: head.y + r * 0.55 + ear))
        back.addLine(to: CGPoint(x: head.x - r * 0.05, y: head.y + r * 0.7))
        back.closeSubpath()
        fill(ctx, path: back)
        let front = CGMutablePath()
        front.move(to: CGPoint(x: head.x + r * 0.05, y: head.y + r * 0.75))
        front.addLine(to: CGPoint(x: head.x + r * 0.45, y: head.y + r * 0.6 + ear))
        front.addLine(to: CGPoint(x: head.x + r * 0.9, y: head.y + r * 0.35))
        front.closeSubpath()
        fill(ctx, path: front)

        // 眼睛（挖空）
        punchEye(ctx, center: CGPoint(x: head.x + r * 0.42, y: head.y + r * 0.12), radius: max(0.5, r * 0.16))
    }

    /// 两段式腿：简单两骨 IK，关节向后折。
    private static func drawLeg(
        _ ctx: CGContext, from hip: CGPoint, to foot: CGPoint,
        upper: CGFloat, lower: CGFloat, width: CGFloat, bendBack: Bool, thigh: CGFloat
    ) {
        var target = foot
        var dx = target.x - hip.x, dy = target.y - hip.y
        var d = hypot(dx, dy)
        let maxD = upper + lower - 0.05
        if d > maxD {
            target = CGPoint(x: hip.x + dx / d * maxD, y: hip.y + dy / d * maxD)
            dx = target.x - hip.x; dy = target.y - hip.y; d = maxD
        }
        d = max(d, abs(upper - lower) + 0.1)
        let base = atan2(dy, dx)
        let cosA = max(-1, min(1, (upper * upper + d * d - lower * lower) / (2 * upper * d)))
        let alpha = acos(cosA)
        let angle = bendBack ? base - alpha : base + alpha
        let knee = CGPoint(x: hip.x + cos(angle) * upper, y: hip.y + sin(angle) * upper)

        let path = CGMutablePath()
        path.move(to: hip)
        path.addLine(to: knee)
        stroke(ctx, path: path, width: width * (1 + thigh * 0.5))
        let shin = CGMutablePath()
        shin.move(to: knee)
        shin.addLine(to: target)
        stroke(ctx, path: shin, width: width)
        // 小爪子
        ctx.fillEllipse(in: CGRect(x: target.x - width * 0.55, y: target.y - width * 0.5,
                                   width: width * 1.35, height: width))
    }

    /// 渐细的贝塞尔曲线（尾巴）
    private static func drawTapered(
        _ ctx: CGContext, p0: CGPoint, c1: CGPoint, c2: CGPoint, p3: CGPoint,
        startWidth: CGFloat, endWidth: CGFloat
    ) {
        func point(_ t: CGFloat) -> CGPoint {
            let u = 1 - t
            let x = u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p3.x
            let y = u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p3.y
            return CGPoint(x: x, y: y)
        }
        let steps = 14
        var previous = point(0)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let current = point(t)
            let path = CGMutablePath()
            path.move(to: previous)
            path.addLine(to: current)
            stroke(ctx, path: path, width: startWidth + (endWidth - startWidth) * t)
            previous = current
        }
    }
}
