import AppKit
import QuartzCore

/// 菜单栏逐帧动画。
///
/// 不直接替换 `NSStatusItem.button.image`：每次替换都会让菜单栏在深浅色外观下重新
/// 快照整个状态项，实测会持续吃掉 7–8% CPU，并把 WindowServer 一起拖高。
/// 这里改成 Core Animation 在图层里播放帧，App 不需要为每一帧醒来。
final class RunnerAnimationView: NSView {
    private let contentLayer = CALayer()
    private let maskLayer = CALayer()
    private let keyframe = CAKeyframeAnimation(keyPath: "contents")
    private var frameCount = 0
    private var interval: TimeInterval = 0.1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        contentLayer.contentsGravity = .resizeAspect
        contentLayer.masksToBounds = true
        contentLayer.mask = maskLayer
        maskLayer.contentsGravity = .resizeAspect
        maskLayer.masksToBounds = true
        layer?.addSublayer(contentLayer)

        keyframe.calculationMode = .discrete
        keyframe.repeatCount = .infinity
        keyframe.isRemovedOnCompletion = false
        keyframe.duration = 1
        updateTint()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 动画只是装饰，点击要继续落到下面的状态栏按钮。
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = bounds
        maskLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    func setFrames(_ frames: [NSImage]) {
        let images = frames.compactMap { image -> CGImage? in
            var rect = CGRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        guard !images.isEmpty else {
            contentLayer.isHidden = true
            return
        }

        contentLayer.isHidden = false
        frameCount = images.count
        keyframe.values = images
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.removeAnimation(forKey: "runner")
        maskLayer.add(keyframe, forKey: "runner")
        CATransaction.commit()
        applySpeed()
    }

    func setInterval(_ interval: TimeInterval) {
        let interval = max(interval, 1.0 / 30.0)
        guard abs(interval - self.interval) > 0.0005 else { return }
        self.interval = interval
        applySpeed()
    }

    private func applySpeed() {
        guard frameCount > 0 else { return }
        // keyframe 的基准周期是 1 秒，用 layer.speed 平滑改变播放速度，
        // 不重新添加动画，因此不会每秒跳回第一帧。
        let cycle = max(Double(frameCount) * interval, 0.001)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.timeOffset = maskLayer.convertTime(CACurrentMediaTime(), from: nil)
        maskLayer.beginTime = CACurrentMediaTime()
        maskLayer.speed = Float(1.0 / cycle)
        CATransaction.commit()
    }

    private func updateTint() {
        var color = NSColor.labelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.labelColor.usingColorSpace(.deviceRGB) ?? color
        }
        color = color.withAlphaComponent(1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.backgroundColor = color.cgColor
        CATransaction.commit()
    }

}
