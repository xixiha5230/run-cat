import AppKit
import QuartzCore
import SwiftUI

/// 桌宠本体的呼吸/歪头/抖动/跳跃全部交给 Core Animation，
/// 避免 SwiftUI 的 repeatForever 持续占用主线程。
struct PetSpriteLayer: NSViewRepresentable {
    let state: PetState
    let sleeping: Bool
    let scale: CGFloat

    func makeNSView(context: Context) -> PetSpriteNSView {
        let view = PetSpriteNSView()
        view.configure(state: state, sleeping: sleeping, scale: scale)
        return view
    }

    func updateNSView(_ view: PetSpriteNSView, context: Context) {
        view.configure(state: state, sleeping: sleeping, scale: scale)
    }
}

final class PetSpriteNSView: NSView {
    private let containerLayer = CALayer()
    private let imageLayer = CALayer()
    private var lastKey = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        containerLayer.masksToBounds = false
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.masksToBounds = false
        imageLayer.shadowColor = NSColor.black.cgColor
        imageLayer.shadowOpacity = 0.22
        imageLayer.shadowOffset = CGSize(width: 0, height: -4)
        layer?.addSublayer(containerLayer)
        containerLayer.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = bounds
        imageLayer.frame = containerLayer.bounds
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2
        containerLayer.contentsScale = imageLayer.contentsScale
        CATransaction.commit()
    }

    func configure(state: PetState, sleeping: Bool, scale: CGFloat) {
        let key = "\(state.rawValue)-\(sleeping)-\(scale)"
        guard key != lastKey else { return }
        lastKey = key

        let image: NSImage?
        if sleeping {
            image = PetAssets.sleep
        } else if state == .done {
            image = PetAssets.done
        } else {
            image = PetAssets.normal
        }

        var rect = CGRect(origin: .zero, size: image?.size ?? .zero)
        let cgImage = image?.cgImage(forProposedRect: &rect, context: nil, hints: nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage
        imageLayer.shadowRadius = 5 * scale
        imageLayer.shadowOffset = CGSize(width: 0, height: -4 * scale)
        imageLayer.removeAllAnimations()
        containerLayer.removeAllAnimations()
        CATransaction.commit()

        addBreathing(sleeping: sleeping)
        addStateAnimation(state: state)
    }

    private func addBreathing(sleeping: Bool) {
        let duration = sleeping ? 3.6 : 3.2
        let scaleX = sleeping ? 1.012 : 1.025
        let scaleY = sleeping ? 1.045 : 0.975
        for (keyPath, peak) in [
            ("transform.scale.x", scaleX),
            ("transform.scale.y", scaleY)
        ] {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = [1.0, peak, 1.0]
            animation.keyTimes = [0, 0.5, 1]
            animation.duration = duration
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            imageLayer.add(animation, forKey: keyPath)
        }
    }

    private func addStateAnimation(state: PetState) {
        switch state {
        case .busy:
            let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            animation.values = [-5.0 * .pi / 180, 5.0 * .pi / 180, -5.0 * .pi / 180]
            animation.keyTimes = [0, 0.5, 1]
            animation.duration = 1.4
            animation.repeatCount = .infinity
            add(animation, to: containerLayer)
        case .attention:
            let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
            animation.values = [-6.0, 6.0, -6.0]
            animation.keyTimes = [0, 0.5, 1]
            animation.duration = 0.22
            animation.repeatCount = .infinity
            add(animation, to: containerLayer)
        case .done:
            let animation = CAKeyframeAnimation(keyPath: "transform.translation.y")
            animation.values = [0.0, 24.0, 0.0]
            animation.keyTimes = [0, 0.5, 1]
            animation.duration = 0.6
            animation.repeatCount = 3
            add(animation, to: containerLayer)
        case .idle:
            break
        }
    }

    private func add(_ animation: CAKeyframeAnimation, to layer: CALayer) {
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "state")
    }
}
