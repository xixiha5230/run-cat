import AppKit
import CoreText
import QuartzCore

/// Cat Pet 桌宠的原生实现。几何、配色、缓动全部按原版 styles.css 换算：
/// - 所有持续动画用 `PetKeyframes`（CSS @keyframes 的声明式移植）生成 Core Animation，
///   由渲染服务插值，主线程不参与逐帧；
/// - drop-shadow / text-shadow / 描边都预渲染进位图，避免图层实时阴影的离屏渲染；
/// - 文字按「窗口 backing × 缩放」的像素密度排版，60% 缩放下也是 1:1 像素。
final class PetCanvasView: NSView {
    private enum Metrics {
        static let stage = CGSize(width: 240, height: 270)
        static let pet: CGFloat = 120
        static let stagePaddingBottom: CGFloat = 10
        static let bubbleGap: CGFloat = 8
        static let imagePad: CGFloat = 20
    }

    private enum Mode: Equatable {
        case idle, busy, attention, done, sleep
    }

    private enum Palette {
        static let green = color(0x2F9E5B)
        static let red = color(0xE5484D)
        static let ink = color(0x1F2328)
        static let muted = color(0x6B7280)
    }

    // MARK: Public API

    var scale: CGFloat = 1 {
        didSet {
            guard scale != oldValue else { return }
            layoutStage()
            refreshScaleDependentContent()
        }
    }
    var animationFPS: Double = 60 {
        didSet {
            guard abs(animationFPS - oldValue) >= 0.5 else { return }
            RunCatAnimationRate.petFPS = Float(min(max(animationFPS, 15), 120))
            scheduleAnimationReinstall()
        }
    }
    var sleeping = false {
        didSet {
            guard sleeping != oldValue else { return }
            render()
        }
    }
    var transientText: String? {
        didSet {
            guard transientText != oldValue else { return }
            updateBubble()
        }
    }
    var onClick: () -> Void = {}
    var onDragBegan: () -> Void = {}
    var onDragEnded: () -> Void = {}
    var onContextMenu: () -> Void = {}

    // MARK: Layers

    private let stageLayer = CALayer()

    private let bubbleLayer = CALayer()
    private let bubbleArt = CALayer()

    private let petRoot = CALayer()
    private let ringLayer = CAShapeLayer()
    private let groundShadow = CAGradientLayer()
    private let petWrap = CALayer()
    private let normalImage = PetImageLayer()
    private let doneImage = PetImageLayer()
    private let sleepImage = PetImageLayer()
    private let flowerContainer = CALayer()
    private let sweatContainer = CALayer()
    private let badgeLayer = CALayer()
    private let zzzContainer = CALayer()

    private var flowers: [(layer: CALayer, animation: CSSAnimation)] = []
    private var drops: [(layer: CALayer, animation: CSSAnimation)] = []
    private var zees: [(layer: CALayer, animation: CSSAnimation, size: CGFloat, color: UInt32, letter: String)] = []

    // MARK: State

    private var view = PetViewState.idle
    private var mode: Mode = .idle
    private var happy = false
    private var happyWork: DispatchWorkItem?
    private var hovering = false
    private var rendered = false

    /// 记录当前挂着的 CSS 动画名，名字不变就不重启（与浏览器行为一致）。
    private var imageAnimation = ""
    private var imageAnimationLayer: PetImageLayer?
    private var wrapAnimation = ""
    private var ringActive = false
    private var sweatActive = false
    private var flowersActive = false
    private var zzzActive = false
    private var badgeShown = false
    private var badgeSymbol = ""

    private var bubbleShown = false
    private var bubbleCache: [String: BubbleRender] = [:]
    private var dotsTimer: Timer?
    private var dotsStep = 0
    private var animationsPaused = false
    private var fpsApplyWorkItem: DispatchWorkItem?

    private var trackingArea: NSTrackingArea?
    private var mouseDownEvent: NSEvent?
    private var mouseDownPoint: NSPoint?
    private var dragged = false
    private var dragHandedOff = false
    private var suppressClick = false
    private var dragReleaseTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        buildLayers()
        layoutStage()
        render()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        layoutStage()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshScaleDependentContent()
    }

    func apply(view next: PetViewState) {
        guard next != view else { return }
        let previous = view
        view = next
        // App.tsx：同状态下文本变化（新的完成/新的确认）时重启 #pet-wrap 的动画
        let restartWrap = rendered
            && previous.state == next.state
            && previous.text != next.text
            && (next.state == .done || next.state == .attention)
        render(restartWrap: restartWrap)
    }

    /// 摸头：body.happy 持续 1.4s，#pet-wrap 播一次 0.55s 的 hop。
    func playHappy() {
        happyWork?.cancel()
        happy = true
        render()
        let work = DispatchWorkItem { [weak self] in
            self?.happy = false
            self?.render()
        }
        happyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    /// 息屏、隐藏或完全被遮挡时冻结整棵图层树；恢复时从当前进度继续。
    func setAnimationsPaused(_ paused: Bool) {
        guard paused != animationsPaused else { return }
        animationsPaused = paused
        if paused {
            dotsTimer?.invalidate()
            dotsTimer = nil
            removeAnimationsForSettle()
        } else {
            render()
        }
    }

    /// 滑动条拖动时合并重装，避免每个像素都重建整棵动画树。
    private func scheduleAnimationReinstall() {
        fpsApplyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.removeAnimationsForSettle()
            self.render()
        }
        fpsApplyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    var animationDiagnostics: String {
        let imageAnimations = [normalImage, doneImage, sleepImage]
            .map { $0.animationKeys()?.count ?? 0 }
            .map(String.init)
            .joined(separator: "/")
        let active = [normalImage, doneImage, sleepImage]
            .compactMap { $0.animation(forKey: "css") }
            .first
        let caFPS = active?.preferredFrameRateRange.preferred.map { Int($0.rounded()) } ?? -1
        return "mode=\(String(describing: mode)) paused=\(animationsPaused) fps=\(Int(animationFPS.rounded())) caFPS=\(caFPS) stageSpeed=\(Int(stageLayer.speed)) imageAnims=\(imageAnimations) layers=\(Self.layerCount(stageLayer)) anims=\(Self.animationCount(stageLayer))"
    }

    private static func layerCount(_ layer: CALayer) -> Int {
        1 + (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1) }
    }

    private static func animationCount(_ layer: CALayer) -> Int {
        (layer.animationKeys()?.count ?? 0)
            + (layer.sublayers ?? []).reduce(0) { $0 + animationCount($1) }
    }

    // MARK: - Build

    private func buildLayers() {
        guard let root = layer else { return }
        disableActions {
            stageLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
            stageLayer.bounds = CGRect(origin: .zero, size: Metrics.stage)
            root.addSublayer(stageLayer)

            buildPet()
            buildBubble()
        }
        loadImages()
    }

    private func buildBubble() {
        bubbleLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        bubbleLayer.position = CGPoint(
            x: Metrics.stage.width / 2,
            y: Metrics.stagePaddingBottom + Metrics.pet + Metrics.bubbleGap
        )
        bubbleLayer.zPosition = 2
        bubbleLayer.allowsGroupOpacity = true
        bubbleLayer.opacity = 0
        bubbleLayer.transform = CATransform3DMakeScale(0.6, 0.6, 1)
        bubbleArt.contentsGravity = .resize
        bubbleLayer.addSublayer(bubbleArt)
        stageLayer.addSublayer(bubbleLayer)
    }

    private func buildPet() {
        let size = Metrics.pet
        petRoot.frame = CGRect(
            x: (Metrics.stage.width - size) / 2,
            y: Metrics.stagePaddingBottom,
            width: size,
            height: size
        )
        stageLayer.addSublayer(petRoot)

        // #ring：top 55%、宽高 150% + 4px 边框，以中心缩放
        ringLayer.bounds = CGRect(x: 0, y: 0, width: 188, height: 188)
        ringLayer.position = CGPoint(x: size / 2, y: size * 0.45)
        ringLayer.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 184, height: 184), transform: nil)
        ringLayer.fillColor = nil
        ringLayer.strokeColor = Palette.red.cgColor
        ringLayer.lineWidth = 4
        ringLayer.opacity = 0
        petRoot.addSublayer(ringLayer)

        // #shadow：radial-gradient(ellipse, rgba(0,0,0,.25), transparent 70%)
        groundShadow.type = .radial
        groundShadow.colors = [
            NSColor.black.withAlphaComponent(0.25).cgColor,
            NSColor.black.withAlphaComponent(0).cgColor
        ]
        groundShadow.locations = [0, 0.99]
        groundShadow.startPoint = CGPoint(x: 0.5, y: 0.5)
        groundShadow.endPoint = CGPoint(x: 1, y: 1)
        groundShadow.shouldRasterize = true
        petRoot.addSublayer(groundShadow)
        layoutGroundShadow(sleep: false)

        petWrap.anchorPoint = CGPoint(x: 0.5, y: 0)
        petWrap.frame = CGRect(x: 0, y: 0, width: size, height: size)
        petRoot.addSublayer(petWrap)

        for image in [normalImage, doneImage] {
            image.anchorPoint = CGPoint(x: 0.5, y: 0)
            image.frame = CGRect(x: 0, y: 0, width: size, height: size)
            petWrap.addSublayer(image)
        }
        // #img-sleep：left -30%，宽 160%，贴底
        let sleepSize = CGSize(width: size * 1.6, height: size * 1.6 * 300 / 512)
        sleepImage.anchorPoint = CGPoint(x: 0.5, y: 0)
        sleepImage.frame = CGRect(x: -size * 0.3, y: 0, width: sleepSize.width, height: sleepSize.height)
        petWrap.addSublayer(sleepImage)
        doneImage.opacity = 0
        sleepImage.opacity = 0

        flowerContainer.frame = petWrap.frame
        petRoot.addSublayer(flowerContainer)
        sweatContainer.frame = petWrap.frame
        petRoot.addSublayer(sweatContainer)
        buildFlowers()
        buildSweat()

        // #badge：top 0、right 2px、24×24
        badgeLayer.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        badgeLayer.position = CGPoint(x: size - 2 - 12, y: size - 12)
        badgeLayer.cornerRadius = 12
        badgeLayer.backgroundColor = Palette.red.cgColor
        badgeLayer.shadowColor = NSColor.black.cgColor
        badgeLayer.shadowOpacity = 0.3
        badgeLayer.shadowRadius = 3
        badgeLayer.shadowOffset = CGSize(width: 0, height: -2)
        badgeLayer.shadowPath = CGPath(ellipseIn: badgeLayer.bounds, transform: nil)
        badgeLayer.shouldRasterize = true
        badgeLayer.transform = CATransform3DMakeScale(0.0001, 0.0001, 1)
        petRoot.addSublayer(badgeLayer)

        // body.sleep.has-sleep #zzz：top -34px、left 122px、60×70
        zzzContainer.frame = CGRect(x: 122, y: size + 34 - 70, width: 60, height: 70)
        petRoot.addSublayer(zzzContainer)
        buildZzz()
    }

    private func buildFlowers() {
        // (size, color, delay, dx, rotate, left, top) —— 百分比已换算为 120px 下的值
        let specs: [(CGFloat, UInt32, CFTimeInterval, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (18, 0xFF8FB1, 0.0, -14, -120, -7.2, 26.4),
            (15, 0xFFD447, 0.4, 14, 140, 120 + 7.2 - 15, 14.4),
            (13, 0xC7A6FF, 0.8, -8, 100, 31.2, -9.6),
            (16, 0xFF9F7A, 1.2, 10, -90, 120 - 28.8 - 16, -7.2),
            (12, 0xFFB3C9, 1.6, -12, 160, -12, 62.4),
            (14, 0x8FD18F, 2.0, 12, -150, 120 + 12 - 14, 57.6)
        ]
        for (size, color, delay, dx, rotation, left, top) in specs {
            let pad: CGFloat = 3
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: size + pad * 2, height: size + pad * 2)
            layer.position = CGPoint(x: left + size / 2, y: Metrics.pet - top - size / 2)
            layer.opacity = 0
            layer.contents = Self.flowerImage(size: size, pad: pad, color: color)
            layer.contentsScale = Self.artScale
            layer.contentsGravity = .resize
            flowerContainer.addSublayer(layer)
            let animation = CSSAnimation(
                name: "bloom",
                keyframes: PetKeyframes.bloom(dx: dx, rotation: rotation),
                duration: 2.4,
                timing: CSSTiming.easeOut,
                delay: delay
            )
            flowers.append((layer, animation))
        }
    }

    private func buildSweat() {
        // (width, dx, delay, left, top)
        let specs: [(CGFloat, CGFloat, CFTimeInterval, CGFloat, CGFloat)] = [
            (9, 3, 0.0, 120 - 12 - 9, 19.2),
            (6, -4, 0.6, 4.8, 45.6),
            (5, 4, 1.2, 120 - 2.4 - 5, 55.2)
        ]
        for (width, dx, delay, left, top) in specs {
            let height = width * 1.8
            let pad: CGFloat = 3
            let paddedWidth = width + pad * 2
            let paddedHeight = height + pad * 2
            let layer = CALayer()
            // transform-origin: 50% 0
            layer.anchorPoint = CGPoint(
                x: (pad + width / 2) / paddedWidth,
                y: (pad + height) / paddedHeight
            )
            layer.bounds = CGRect(x: 0, y: 0, width: paddedWidth, height: paddedHeight)
            layer.position = CGPoint(x: left + width / 2, y: Metrics.pet - top)
            layer.opacity = 0
            layer.contents = Self.dropImage(width: width, pad: pad)
            layer.contentsScale = Self.artScale
            layer.contentsGravity = .resize
            sweatContainer.addSublayer(layer)
            let animation = CSSAnimation(
                name: "sweat",
                keyframes: PetKeyframes.sweat(dx: dx),
                duration: 1.8,
                timing: CSSTiming.easeIn,
                delay: delay
            )
            drops.append((layer, animation))
        }
    }

    private func buildZzz() {
        let specs: [(String, CGFloat, UInt32, CFTimeInterval)] = [
            ("z", 16, 0x8B9CF0, 0),
            ("z", 21, 0xA48BF0, 1.2),
            ("Z", 27, 0x7FB2F5, 2.4)
        ]
        for (letter, size, color, delay) in specs {
            let layer = CALayer()
            layer.opacity = 0
            zzzContainer.addSublayer(layer)
            let animation = CSSAnimation(
                name: "z",
                keyframes: PetKeyframes.zee,
                duration: 3.6,
                timing: CSSTiming.easeOut,
                delay: delay
            )
            zees.append((layer, animation, size, color, letter))
        }
        layoutZzz()
    }

    private func layoutZzz() {
        let pixelScale = textPixelScale
        for zee in zees {
            let font = Self.zeeFont(size: zee.size)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: zee.letter,
                attributes: [.font: font]
            ))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let height = ceil(font.ascender - font.descender + font.leading)
            let box = CGSize(width: ceil(width), height: height)
            let pad: CGFloat = 8
            disableActions {
                zee.layer.bounds = CGRect(
                    origin: .zero,
                    size: CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
                )
                // left: 4px; bottom: 0；transform-origin 默认居中
                zee.layer.position = CGPoint(x: 4 + box.width / 2, y: box.height / 2)
                zee.layer.contentsScale = pixelScale
                zee.layer.contentsGravity = .resize
                zee.layer.contents = Self.zeeImage(
                    letter: zee.letter,
                    font: font,
                    color: zee.color,
                    box: box,
                    pad: pad,
                    scale: pixelScale
                )
            }
        }
    }

    private func loadImages() {
        let pet = CGSize(width: Metrics.pet, height: Metrics.pet)
        normalImage.setImage(PetAssets.normal, box: pet)
        doneImage.setImage(PetAssets.done, box: pet)
        sleepImage.setImage(PetAssets.sleep, box: sleepImage.bounds.size)
    }

    // MARK: - Layout

    private func layoutStage() {
        guard bounds.width > 0 else { return }
        disableActions {
            stageLayer.position = CGPoint(x: bounds.midX, y: 0)
            stageLayer.transform = CATransform3DMakeScale(scale, scale, 1)
            updateRasterizationScales()
        }
        updateTrackingAreas()
    }

    private func updateRasterizationScales() {
        let screenScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let rasterScale = screenScale / max(scale, 0.1)
        bubbleLayer.rasterizationScale = rasterScale
        badgeLayer.rasterizationScale = rasterScale
        groundShadow.rasterizationScale = rasterScale
    }

    private func layoutGroundShadow(sleep: Bool) {
        // width 70%（睡觉 140%）、height 12、bottom -6px、水平居中
        let width = Metrics.pet * (sleep ? 1.4 : 0.7)
        disableActions {
            groundShadow.frame = CGRect(x: (Metrics.pet - width) / 2, y: -6, width: width, height: 12)
        }
    }

    private var textPixelScale: CGFloat {
        (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) * max(scale, 0.1)
    }

    private func refreshScaleDependentContent() {
        bubbleCache.removeAll()
        layoutZzz()
        badgeSymbol = ""
        updateBadgeGlyph()
        updateBubble(force: true)
    }

    // MARK: - State → layers（对应 document.body.className 的计算）

    private func render(restartWrap: Bool = false) {
        let nextMode: Mode = sleeping ? .sleep : {
            switch view.state {
            case .idle: return .idle
            case .busy: return .busy
            case .attention: return .attention
            case .done: return .done
            }
        }()
        let previousMode = mode
        mode = nextMode

        updateImages(previous: previousMode)
        updateImageAnimations()
        updateWrapAnimation(restart: restartWrap)
        updateRing()
        updateSweat()
        updateFlowers()
        updateZzz()
        updateBadge()
        updateBubble()
        rendered = true
        if animationsPaused {
            removeAnimationsForSettle()
        }
    }

    /// 移除所有持续动画，图层回到静态模型值；恢复时由 render() 重新安装。
    private func removeAnimationsForSettle() {
        for layer in [petWrap, normalImage, doneImage, sleepImage, ringLayer, badgeLayer] {
            layer.removeAnimation(forKey: "css")
        }
        for flower in flowers {
            flower.layer.removeAnimation(forKey: "css")
        }
        for drop in drops {
            drop.layer.removeAnimation(forKey: "css")
        }
        for zee in zees {
            zee.layer.removeAnimation(forKey: "css")
        }
        imageAnimation = ""
        imageAnimationLayer = nil
        wrapAnimation = ""
        ringActive = false
        sweatActive = false
        flowersActive = false
        zzzActive = false
    }

    private func updateImages(previous: Mode) {
        let normalOpacity: Float = (mode == .done || mode == .sleep) ? 0 : 1
        let doneOpacity: Float = mode == .done ? 1 : 0
        let sleepOpacity: Float = mode == .sleep ? 1 : 0
        // .pet-img { transition: opacity .25s }
        for (layer, target) in [(normalImage, normalOpacity), (doneImage, doneOpacity), (sleepImage, sleepOpacity)] {
            transition(layer, keyPath: "opacity", to: target, duration: rendered ? 0.25 : 0)
        }
        if (previous == .sleep) != (mode == .sleep) || !rendered {
            layoutGroundShadow(sleep: mode == .sleep)
        }
    }

    private func updateImageAnimations() {
        let visibleLayer: PetImageLayer
        let name: String
        switch mode {
        case .busy:
            visibleLayer = normalImage
            name = "tilt"
        case .done:
            visibleLayer = doneImage
            name = "sway"
        case .sleep:
            visibleLayer = sleepImage
            name = "sleep-breathe"
        case .idle, .attention:
            visibleLayer = normalImage
            name = "breathe"
        }
        guard name != imageAnimation || imageAnimationLayer !== visibleLayer else { return }
        imageAnimation = name
        imageAnimationLayer = visibleLayer
        for layer in [normalImage, doneImage, sleepImage] where layer !== visibleLayer {
            layer.removeAnimation(forKey: "css")
        }
        imageCSSAnimation(name).install(on: visibleLayer, key: "css")
    }

    private func imageCSSAnimation(_ name: String) -> CSSAnimation {
        switch name {
        case "tilt":
            return CSSAnimation(name: name, keyframes: PetKeyframes.tilt, duration: 1.4, timing: CSSTiming.easeInOut)
        case "sway":
            return CSSAnimation(
                name: name,
                keyframes: PetKeyframes.sway,
                duration: 2.2,
                timing: CSSTiming.easeInOut,
                delay: 1.8
            )
        case "sleep-breathe":
            return CSSAnimation(
                name: name,
                keyframes: PetKeyframes.sleepBreathe,
                duration: 3.6,
                timing: CSSTiming.easeInOut
            )
        default:
            return CSSAnimation(name: name, keyframes: PetKeyframes.breathe, duration: 3.2, timing: CSSTiming.easeInOut)
        }
    }

    private func updateWrapAnimation(restart: Bool) {
        // happy 规则写在最后，覆盖 done / attention 的 #pet-wrap 动画
        let name: String
        if happy {
            name = "happy"
        } else {
            switch mode {
            case .attention: name = "shake"
            case .done: name = "hop"
            default: name = ""
            }
        }
        guard name != wrapAnimation || (restart && !name.isEmpty) else { return }
        wrapAnimation = name
        petWrap.removeAnimation(forKey: "css")
        switch name {
        case "happy":
            CSSAnimation(name: name, keyframes: PetKeyframes.hop, duration: 0.55, timing: CSSTiming.easeOut, iterations: 1)
                .install(on: petWrap, key: "css")
        case "hop":
            CSSAnimation(name: name, keyframes: PetKeyframes.hop, duration: 0.6, timing: CSSTiming.easeOut, iterations: 3)
                .install(on: petWrap, key: "css")
        case "shake":
            CSSAnimation(name: name, keyframes: PetKeyframes.shake, duration: 1.3, timing: CSSTiming.easeInOut)
                .install(on: petWrap, key: "css")
        default:
            break
        }
    }

    private func updateRing() {
        let active = mode == .attention
        guard active != ringActive else { return }
        ringActive = active
        ringLayer.removeAnimation(forKey: "css")
        if active {
            CSSAnimation(name: "pulse", keyframes: PetKeyframes.pulse, duration: 1.3, timing: CSSTiming.easeOut)
                .install(on: ringLayer, key: "css")
        }
    }

    private func updateSweat() {
        let active = mode == .busy
        guard active != sweatActive else { return }
        sweatActive = active
        for drop in drops {
            drop.layer.removeAnimation(forKey: "css")
            if active { drop.animation.install(on: drop.layer, key: "css") }
        }
    }

    private func updateFlowers() {
        let active = mode == .done
        guard active != flowersActive else { return }
        flowersActive = active
        for flower in flowers {
            flower.layer.removeAnimation(forKey: "css")
            if active { flower.animation.install(on: flower.layer, key: "css") }
        }
    }

    private func updateZzz() {
        let active = mode == .sleep
        guard active != zzzActive else { return }
        zzzActive = active
        for zee in zees {
            zee.layer.removeAnimation(forKey: "css")
            if active { zee.animation.install(on: zee.layer, key: "css") }
        }
    }

    // MARK: - Badge

    private func updateBadge() {
        disableActions {
            badgeLayer.backgroundColor = (mode == .done ? Palette.green : Palette.red).cgColor
        }
        updateBadgeGlyph()
        let show = mode == .attention || mode == .done
        guard show != badgeShown || !rendered else { return }
        badgeShown = show
        // transition: transform .2s cubic-bezier(.3, 1.6, .5, 1)
        transition(
            badgeLayer,
            keyPath: "transform.scale",
            to: show ? 1 : 0.0001,
            duration: rendered ? 0.2 : 0,
            timing: CSSTiming.badgePop
        )
    }

    private func updateBadgeGlyph() {
        let symbol = view.state == .done ? "✓" : "!"
        let fontSize: CGFloat = mode == .done ? 14 : 16
        let key = "\(symbol)-\(fontSize)"
        guard key != badgeSymbol else { return }
        badgeSymbol = key
        let pixelScale = textPixelScale
        let font = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: symbol,
            attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor.white.cgColor]
        ))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let image = Self.drawImage(size: badgeLayer.bounds.size, scale: pixelScale) { context in
            // line-height: 24px，基线 = 半行距 + ascent
            let natural = font.ascender - font.descender
            let baseline = 24 - ((24 - natural) / 2 + font.ascender)
            context.textPosition = CGPoint(x: (24 - width) / 2, y: baseline)
            CTLineDraw(line, context)
        }
        disableActions {
            badgeLayer.contentsScale = pixelScale
            badgeLayer.contentsGravity = .resize
            badgeLayer.contents = image
        }
    }

    // MARK: - Bubble

    private struct BubbleRender {
        var image: CGImage?
        var size: CGSize
    }

    private func updateBubble(force: Bool = false) {
        updateDotsTimer()
        let hidden = sleeping || (transientText == nil && view.text.isEmpty)
        if hidden {
            if bubbleShown || force {
                bubbleShown = false
                // .hidden { opacity: 0; transform: scale(.6) }，transition .18s
                transition(bubbleLayer, keyPath: "opacity", to: Float(0), duration: rendered ? 0.18 : 0)
                transition(bubbleLayer, keyPath: "transform.scale", to: 0.6, duration: rendered ? 0.18 : 0)
            }
            return
        }

        layoutBubble(bubbleRender())
        if !bubbleShown {
            bubbleShown = true
            transition(bubbleLayer, keyPath: "opacity", to: Float(1), duration: rendered ? 0.18 : 0)
            transition(bubbleLayer, keyPath: "transform.scale", to: 1, duration: rendered ? 0.18 : 0)
        }
    }

    private func bubbleRender() -> BubbleRender {
        // 样式跟 body class 走（body.busy / body.done …），点点动画只给非摸头的 busy 文本
        let dots = transientText == nil && view.state == .busy
        var text = transientText ?? view.text
        if dots, text.hasSuffix("…") { text.removeLast() }
        if dots { text += String(repeating: ".", count: dotsStep) }
        let sub = transientText == nil ? view.sub : ""
        let key = "\(mode)|\(text)|\(sub)|\(textPixelScale)"
        if let cached = bubbleCache[key] { return cached }
        let render = makeBubble(text: text, sub: sub, mode: mode)
        if bubbleCache.count > 32 { bubbleCache.removeAll() }
        bubbleCache[key] = render
        return render
    }

    private func layoutBubble(_ render: BubbleRender) {
        let size = render.size
        let pad = Self.bubbleArtPadding
        disableActions {
            bubbleLayer.bounds = CGRect(origin: .zero, size: size)
            bubbleArt.frame = CGRect(
                x: -pad,
                y: -pad,
                width: size.width + pad * 2,
                height: size.height + pad * 2
            )
            bubbleArt.contentsScale = textPixelScale
            bubbleArt.contents = render.image
        }
    }

    private static let bubbleArtPadding: CGFloat = 20

    private func bubbleStyle(for mode: Mode) -> (background: NSColor, border: NSColor) {
        switch mode {
        case .attention: return (color(0xFFF5F5), Palette.red)
        case .done: return (.white, Palette.green)
        case .busy: return (.white, color(0xE6E8EB))
        case .idle, .sleep: return (.white, color(0xD9DDE3))
        }
    }

    private func makeBubble(text: String, sub: String, mode: Mode) -> BubbleRender {
        let busy = mode == .busy
        let textColor: NSColor
        switch mode {
        case .attention: textColor = Palette.red
        case .done: textColor = Palette.green
        case .busy: textColor = Palette.muted
        case .idle, .sleep: textColor = Palette.ink
        }
        let font = busy
            ? NSFont.systemFont(ofSize: 12, weight: .medium)
            : NSFont.systemFont(ofSize: 13, weight: .semibold)
        let lineHeight = font.pointSize * 1.35
        let textAttributed = NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor.cgColor
        ])

        let maxWidth: CGFloat = 216
        let singleLine = CTLineCreateWithAttributedString(textAttributed)
        let maxContent = Self.lineWidth(singleLine)
        let wrapWidth = min(maxContent, maxWidth)
        let lines = Self.wrap(textAttributed, width: maxContent > maxWidth ? maxWidth : .greatestFiniteMagnitude)

        let subFont = NSFont.systemFont(ofSize: 11)
        var subLine: CTLine?
        var subWidth: CGFloat = 0
        let subLineHeight = ceil(subFont.ascender - subFont.descender + subFont.leading)
        if !sub.isEmpty {
            let attributed = NSAttributedString(string: sub, attributes: [
                .font: subFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): Palette.muted.cgColor
            ])
            let full = CTLineCreateWithAttributedString(attributed)
            if Self.lineWidth(full) > 190 {
                let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                    .font: subFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): Palette.muted.cgColor
                ]))
                subLine = CTLineCreateTruncatedLine(full, 190, .end, ellipsis) ?? full
            } else {
                subLine = full
            }
            subWidth = min(Self.lineWidth(subLine!), 190)
        }

        let contentWidth = ceil(min(max(wrapWidth, subWidth), maxWidth))
        let textHeight = CGFloat(lines.count) * lineHeight
        let contentHeight = ceil(textHeight + (subLine == nil ? 0 : 2 + subLineHeight))
        let padding = busy
            ? NSEdgeInsets(top: 4, left: 10, bottom: 5, right: 10)
            : NSEdgeInsets(top: 7, left: 12, bottom: 8, right: 12)
        let contentSize = CGSize(width: max(contentWidth, 1), height: max(contentHeight, 1))
        let textImage = Self.drawImage(size: contentSize, scale: textPixelScale) { context in
            // CSS 半行距：基线 = 行顶 + (line-height - (ascent+descent))/2 + ascent
            let natural = font.ascender - font.descender
            for (index, line) in lines.enumerated() {
                let top = contentSize.height - CGFloat(index) * lineHeight
                let baseline = top - (lineHeight - natural) / 2 - font.ascender
                let width = Self.lineWidth(line)
                context.textPosition = CGPoint(x: (contentSize.width - width) / 2, y: baseline)
                CTLineDraw(line, context)
            }
            if let subLine {
                let top = contentSize.height - textHeight - 2
                let subNatural = subFont.ascender - subFont.descender
                let baseline = top - (subLineHeight - subNatural) / 2 - subFont.ascender
                let width = Self.lineWidth(subLine)
                context.textPosition = CGPoint(x: (contentSize.width - width) / 2, y: baseline)
                CTLineDraw(subLine, context)
            }
        }
        let size = CGSize(
            width: contentSize.width + padding.left + padding.right + 4,
            height: contentSize.height + padding.top + padding.bottom + 4
        )
        let style = bubbleStyle(for: mode)
        let pad = Self.bubbleArtPadding
        let bodyRect = CGRect(x: pad, y: pad, width: size.width, height: size.height)
        let artImage = Self.drawImage(
            size: CGSize(width: size.width + pad * 2, height: size.height + pad * 2),
            scale: textPixelScale
        ) { context in
            // box-shadow: 0 4px 14px rgba(0,0,0,.18)
            Self.withShadow(
                context,
                dy: 4,
                blur: 14,
                color: NSColor.black.withAlphaComponent(0.18),
                scale: textPixelScale
            ) {
                context.addPath(CGPath(
                    roundedRect: bodyRect,
                    cornerWidth: 14,
                    cornerHeight: 14,
                    transform: nil
                ))
                context.setFillColor(NSColor.white.cgColor)
                context.fillPath()
            }

            let bodyPath = CGPath(
                roundedRect: bodyRect.insetBy(dx: 1, dy: 1),
                cornerWidth: 13,
                cornerHeight: 13,
                transform: nil
            )
            context.addPath(bodyPath)
            context.setFillColor(style.background.cgColor)
            context.fillPath()
            context.addPath(bodyPath)
            context.setStrokeColor(style.border.cgColor)
            context.setLineWidth(2)
            context.strokePath()

            // ::after —— 14×14 菱形，只画下半圈边框
            let tailCenter = CGPoint(x: pad + size.width / 2, y: pad + 1)
            let tail = CGMutablePath()
            tail.move(to: CGPoint(x: tailCenter.x, y: tailCenter.y - 7))
            tail.addLine(to: CGPoint(x: tailCenter.x + 7, y: tailCenter.y))
            tail.addLine(to: CGPoint(x: tailCenter.x, y: tailCenter.y + 7))
            tail.addLine(to: CGPoint(x: tailCenter.x - 7, y: tailCenter.y))
            tail.closeSubpath()
            context.addPath(tail)
            context.setFillColor(style.background.cgColor)
            context.fillPath()

            context.setStrokeColor(style.border.cgColor)
            context.setLineWidth(2)
            context.move(to: CGPoint(x: tailCenter.x - 7, y: tailCenter.y))
            context.addLine(to: CGPoint(x: tailCenter.x, y: tailCenter.y + 7))
            context.addLine(to: CGPoint(x: tailCenter.x + 7, y: tailCenter.y))
            context.strokePath()

            if let textImage {
                context.draw(
                    textImage,
                    in: CGRect(
                        x: pad + 2 + padding.left,
                        y: pad + 2 + padding.bottom,
                        width: contentSize.width,
                        height: contentSize.height
                    )
                )
            }
        }
        return BubbleRender(image: artImage, size: size)
    }

    /// `.dots::after { animation: dots 1.2s steps(4) }`：每 0.3s 换一次点数。
    /// 4 种宽度的气泡位图都缓存着，计时器只换图层内容。
    private func updateDotsTimer() {
        guard !animationsPaused else {
            dotsTimer?.invalidate()
            dotsTimer = nil
            return
        }
        let needsDots = !sleeping && transientText == nil && view.state == .busy && !view.text.isEmpty
        guard needsDots else {
            dotsTimer?.invalidate()
            dotsTimer = nil
            dotsStep = 0
            return
        }
        guard dotsTimer == nil else { return }
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dotsStep = (self.dotsStep + 1) % 4
            self.layoutBubble(self.bubbleRender())
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        dotsTimer = timer
    }

    // MARK: - Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: petRectInView(),
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func petRectInView() -> CGRect {
        let size = Metrics.pet * scale
        return CGRect(
            x: bounds.midX - size / 2,
            y: Metrics.stagePaddingBottom * scale,
            width: size,
            height: size
        )
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ value: Bool) {
        guard value != hovering else { return }
        hovering = value
        // .pet-img { transition: filter .3s }
        for image in [normalImage, doneImage, sleepImage] {
            image.setHover(value, duration: 0.3)
        }
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        dragged = false
        dragHandedOff = false
        suppressClick = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard !dragged,
              hypot(point.x - start.x, point.y - start.y) > 3 * scale,
              let downEvent = mouseDownEvent else {
            return
        }

        dragged = true
        dragHandedOff = true
        mouseDownEvent = nil
        mouseDownPoint = nil
        onDragBegan()

        // 交给 Window Server 拖动，与普通窗口使用同一条原生移动链路。
        window?.performDrag(with: downEvent)
        watchDragRelease()
    }

    override func mouseUp(with event: NSEvent) {
        if dragged || dragHandedOff || suppressClick {
            finishDrag()
        } else {
            onClick()
        }
        suppressClick = false
        mouseDownEvent = nil
        mouseDownPoint = nil
        dragged = false
        dragHandedOff = false
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu()
    }

    /// Window Server 接管拖动后可能收不到 mouseUp；这里只看按键是否释放，
    /// 用于保存位置和恢复命中区域，不参与窗口移动。
    private func watchDragRelease() {
        dragReleaseTimer?.invalidate()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if NSEvent.pressedMouseButtons & 0x1 == 0 {
                self.finishDrag()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragReleaseTimer = timer
    }

    private func finishDrag() {
        guard dragHandedOff else { return }
        dragHandedOff = false
        dragged = false
        suppressClick = true
        mouseDownEvent = nil
        mouseDownPoint = nil
        dragReleaseTimer?.invalidate()
        dragReleaseTimer = nil
        onDragEnded()
    }

    // MARK: - Transitions

    /// CSS transition：从当前呈现值过渡到目标值，中途打断也不跳变。
    private func transition<T>(
        _ layer: CALayer,
        keyPath: String,
        to value: T,
        duration: CFTimeInterval,
        timing: CAMediaTimingFunction = CSSTiming.ease
    ) {
        let from = layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        disableActions { layer.setValue(value, forKeyPath: keyPath) }
        guard duration > 0, let from else {
            layer.removeAnimation(forKey: "transition.\(keyPath)")
            return
        }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = value
        animation.duration = duration
        animation.timingFunction = timing
        animation.preferredFrameRateRange = RunCatAnimationRate.pet
        layer.add(animation, forKey: "transition.\(keyPath)")
    }

    private func disableActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: - Drawing helpers

    fileprivate static let artScale: CGFloat = 4

    fileprivate static func drawImage(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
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

    private static func lineWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
    }

    private static func wrap(_ text: NSAttributedString, width: CGFloat) -> [CTLine] {
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        var lines: [CTLine] = []
        var start = 0
        while start < text.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            guard count > 0 else { break }
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
            start += count
        }
        return lines.isEmpty ? [CTLineCreateWithAttributedString(text)] : lines
    }

    /// CSS `drop-shadow(x y blur color)` 的近似：CG 阴影 blur 与 CSS blur 同量纲。
    fileprivate static func withShadow(
        _ context: CGContext,
        dy: CGFloat,
        blur: CGFloat,
        color: NSColor,
        scale: CGFloat,
        draw: () -> Void
    ) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -dy * scale), blur: blur * scale, color: color.cgColor)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Defs.tsx 的 #drop：viewBox 0 0 10 18，渐变填充 + 细描边 + 高光。
    private static func dropImage(width: CGFloat, pad: CGFloat) -> CGImage? {
        let height = width * 1.8
        let size = CGSize(width: width + pad * 2, height: height + pad * 2)
        return drawImage(size: size, scale: artScale) { context in
            withShadow(context, dy: 1, blur: 1, color: NSColor(srgbRed: 30 / 255, green: 90 / 255, blue: 160 / 255, alpha: 0.35), scale: artScale) {
                context.saveGState()
                // 转到 SVG 坐标系（y 向下）
                context.translateBy(x: pad, y: pad + height)
                context.scaleBy(x: width / 10, y: -width / 10)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 5, y: 0))
                path.addCurve(to: CGPoint(x: 8.6, y: 10.2), control1: CGPoint(x: 5.6, y: 3), control2: CGPoint(x: 7.2, y: 7))
                let center = CGPoint(x: 5, y: 10.2 + sqrt(4.3 * 4.3 - 3.6 * 3.6))
                let start = atan2(10.2 - center.y, 8.6 - center.x)
                let end = atan2(10.2 - center.y, 1.4 - center.x) + 2 * .pi
                path.addArc(center: center, radius: 4.3, startAngle: start, endAngle: end, clockwise: false)
                path.addCurve(to: CGPoint(x: 5, y: 0), control1: CGPoint(x: 2.8, y: 7), control2: CGPoint(x: 4.4, y: 3))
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

    /// Defs.tsx 的 #flower：viewBox 0 0 20 20，五瓣 + 花心 + 高光。
    private static func flowerImage(size: CGFloat, pad: CGFloat, color petal: UInt32) -> CGImage? {
        let canvas = CGSize(width: size + pad * 2, height: size + pad * 2)
        return drawImage(size: canvas, scale: artScale) { context in
            withShadow(context, dy: 1, blur: 1, color: NSColor.black.withAlphaComponent(0.18), scale: artScale) {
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

    private static func zeeFont(size: CGFloat) -> NSFont {
        NSFont(name: "ChalkboardSE-Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .heavy)
    }

    /// Zzz：1.5px 白描边（paint-order: stroke fill）+ text-shadow 0 2px 4px。
    private static func zeeImage(
        letter: String,
        font: NSFont,
        color fill: UInt32,
        box: CGSize,
        pad: CGFloat,
        scale: CGFloat
    ) -> CGImage? {
        let canvas = CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [.font: font]))
        let baseline = pad - font.descender + font.leading / 2
        return drawImage(size: canvas, scale: scale) { context in
            withShadow(context, dy: 2, blur: 4, color: NSColor(srgbRed: 70 / 255, green: 80 / 255, blue: 160 / 255, alpha: 0.25), scale: scale) {
                context.textPosition = CGPoint(x: pad, y: baseline)
                context.setTextDrawingMode(.stroke)
                context.setLineWidth(1.5)
                context.setLineJoin(.round)
                context.setStrokeColor(NSColor.white.cgColor)
                CTLineDraw(line, context)
                context.textPosition = CGPoint(x: pad, y: baseline)
                context.setTextDrawingMode(.fill)
                context.setFillColor(color(fill).cgColor)
                let filled = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [
                    .font: font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(fill).cgColor
                ]))
                CTLineDraw(filled, context)
            }
        }
    }
}

/// `.pet-img`：图片 + 预渲染的 drop-shadow；hover 时淡入另一张更深的阴影 + brightness(1.04)。
private final class PetImageLayer: CALayer {
    private let normalArt = CALayer()
    private let hoverArt = CALayer()
    private let pad: CGFloat = 20

    override init() {
        super.init()
        masksToBounds = false
        hoverArt.opacity = 0
        addSublayer(normalArt)
        addSublayer(hoverArt)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        normalArt.frame = bounds.insetBy(dx: -pad, dy: -pad)
        hoverArt.frame = normalArt.frame
        CATransaction.commit()
    }

    func setImage(_ image: NSImage?, box: CGSize) {
        guard let image, let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        normalArt.contents = render(source, box: box, dy: 4, blur: 6, alpha: 0.28, brightness: 1)
        hoverArt.contents = render(source, box: box, dy: 6, blur: 10, alpha: 0.32, brightness: 1.04)
        for art in [normalArt, hoverArt] {
            art.contentsScale = 2
            art.minificationFilter = .trilinear
        }
        setNeedsLayout()
    }

    func setHover(_ hover: Bool, duration: CFTimeInterval) {
        let from = hoverArt.presentation()?.opacity ?? hoverArt.opacity
        let to: Float = hover ? 1 : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverArt.opacity = to
        normalArt.opacity = 1 - to
        CATransaction.commit()
        for (layer, start, end) in [(hoverArt, from, to), (normalArt, 1 - from, 1 - to)] {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = start
            animation.toValue = end
            animation.duration = duration
            animation.timingFunction = CSSTiming.ease
            animation.preferredFrameRateRange = RunCatAnimationRate.pet
            layer.add(animation, forKey: "hover")
        }
    }

    /// object-fit: contain + object-position: 50% 100%，再叠 drop-shadow 和 brightness。
    private func render(_ source: CGImage, box: CGSize, dy: CGFloat, blur: CGFloat, alpha: CGFloat, brightness: CGFloat) -> CGImage? {
        let scale: CGFloat = 2
        let ratio = CGFloat(source.width) / CGFloat(source.height)
        var fitted = CGSize(width: box.width, height: box.width / ratio)
        if fitted.height > box.height {
            fitted = CGSize(width: box.height * ratio, height: box.height)
        }
        let rect = CGRect(x: pad + (box.width - fitted.width) / 2, y: pad, width: fitted.width, height: fitted.height)
        let canvas = CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
        return PetCanvasView.drawImage(size: canvas, scale: scale) { context in
            PetCanvasView.withShadow(context, dy: dy, blur: blur, color: NSColor.black.withAlphaComponent(alpha), scale: scale) {
                context.draw(source, in: rect)
            }
            if brightness > 1 {
                // brightness(1.04)：叠一层 4% 的自身（透明处叠加为 0）
                context.saveGState()
                context.setBlendMode(.plusLighter)
                context.setAlpha(brightness - 1)
                context.draw(source, in: rect)
                context.restoreGState()
            }
        }
    }
}

private func color(_ value: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: 1
    )
}
