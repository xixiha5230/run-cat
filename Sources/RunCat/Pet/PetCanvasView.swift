import AppKit
import CoreText
import QuartzCore

/// 桌宠画布。角色形象、状态动画、交互动画全部来自 `PetSkin`；
/// 这里只保留通用 UI（气泡、徽章、专注环、地面阴影）与窗口交互。
final class PetCanvasView: NSView {
    private enum UiMode: String {
        case idle, busy, attention, done, sleep
    }

    private(set) var skin: PetSkin
    private var runtime: PetSkinRuntime?

    // MARK: 公共 API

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
            runtime?.setAnimationFPS(animationFPS)
        }
    }

    var sleeping = false {
        didSet {
            guard sleeping != oldValue else { return }
            render(animated: true)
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

    var preferredContentSize: CGSize { skin.pack.stage.size.cgSize }

    // MARK: 图层

    private let stageLayer = CALayer()
    private let groundShadow = CAGradientLayer()
    private let ringLayer = CAShapeLayer()
    private let ringImageLayer = CALayer()
    private let badgeLayer = CALayer()
    private let bubbleLayer = CALayer()
    private let bubbleArt = CALayer()

    // MARK: 状态

    private var view = PetViewState.idle
    private var mode: UiMode = .idle
    private var rendered = false
    private var animationsPaused = false

    private var bubbleShown = false
    private var bubbleCache: [String: BubbleRender] = [:]
    private var bubbleHitImage: CGImage?
    private var bubbleHitMask: AlphaHitMask?
    private var dotsTimer: Timer?
    private var dotsStep = 0

    private var badgeShown = false
    private var badgeKind = ""
    private var ringShown = false

    private var trackingArea: NSTrackingArea?
    private var hoverActive = false
    private var mouseDownEvent: NSEvent?
    private var mouseDownPoint: NSPoint?
    private var dragged = false
    private var dragHandedOff = false
    private var suppressClick = false
    private var dragReleaseTimer: Timer?

    // MARK: 生命周期

    init(frame frameRect: NSRect, skin: PetSkin) {
        self.skin = skin
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        buildBaseLayers()
        rebuildSkin()
        layoutStage()
        render(animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        dotsTimer?.invalidate()
        dragReleaseTimer?.invalidate()
    }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        layoutStage()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        runtime?.backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        refreshScaleDependentContent()
    }

    func setSkin(_ newSkin: PetSkin) {
        guard newSkin != skin else { return }
        skin = newSkin
        hoverActive = false
        rebuildSkin()
        layoutStage()
        render(animated: false)
        updateTrackingAreas()
    }

    /// 指针是否落在真正可见的像素上（角色、气泡、徽章）。
    /// 供窗口做点击穿透：透明区域应让给下层 App。
    func containsInteractiveContent(at viewPoint: CGPoint) -> Bool {
        guard bounds.contains(viewPoint) else { return false }
        let stageSize = skin.pack.stage.size
        let stageScale = max(scale, 0.01)
        let stagePoint = CGPoint(
            x: (viewPoint.x - bounds.midX) / stageScale + stageSize.width / 2,
            y: viewPoint.y / stageScale
        )

        if badgeShown, badgeLayer.opacity > 0.05,
           let point = LayerHitTesting.convert(stagePoint, from: stageLayer, to: badgeLayer) {
            let radius = badgeLayer.bounds.width / 2
            let center = CGPoint(x: badgeLayer.bounds.midX, y: badgeLayer.bounds.midY)
            if hypot(point.x - center.x, point.y - center.y) <= radius + 2 {
                return true
            }
        }

        if bubbleShown, bubbleLayer.opacity > 0.05,
           let image = bubbleArt.cgImageContents,
           let point = LayerHitTesting.convert(stagePoint, from: stageLayer, to: bubbleArt) {
            if bubbleHitImage !== image {
                bubbleHitImage = image
                bubbleHitMask = AlphaHitMask(image: image)
            }
            if let mask = bubbleHitMask {
                let u = (point.x - bubbleArt.bounds.minX) / max(bubbleArt.bounds.width, 1)
                let v = (point.y - bubbleArt.bounds.minY) / max(bubbleArt.bounds.height, 1)
                if mask.contains(u: u, v: v) { return true }
            }
        }

        return runtime?.containsVisiblePixel(at: stagePoint, in: stageLayer) ?? false
    }

    func apply(view next: PetViewState) {
        let previous = view
        guard next != view else {
            // 同状态、同文案时也要确保首次渲染完成。
            if !rendered { render(animated: false) }
            return
        }
        view = next
        let textChanged = previous.text != next.text || previous.sub != next.sub
        render(animated: true, textChanged: textChanged)
    }

    /// 摸头：播放皮肤包里的 poke 交互动画。
    func playHappy() {
        runtime?.playInteraction("poke")
    }

    func playInteraction(_ name: String) {
        runtime?.playInteraction(name)
    }

    func setAnimationsPaused(_ paused: Bool) {
        guard paused != animationsPaused else { return }
        animationsPaused = paused
        runtime?.setPaused(paused)
        if paused {
            dotsTimer?.invalidate()
            dotsTimer = nil
            bubbleLayer.removeAllAnimations()
            badgeLayer.removeAllAnimations()
            ringLayer.removeAllAnimations()
            ringImageLayer.removeAllAnimations()
        } else {
            badgeShown = false
            badgeKind = ""
            ringShown = false
            bubbleShown = false
            render(animated: false)
        }
    }

    var animationDiagnostics: String {
        let runtimeText = runtime.map {
            "parts=\($0.layerCount) anims=\($0.animationCount) ix=\($0.interactionAnimationCount) caFPS=\($0.stateAnimationSummary) frames=\($0.frameAnimationSummary)"
        } ?? "off"
        return "mode=\(mode.rawValue) sleeping=\(sleeping) paused=\(animationsPaused) fps=\(Int(animationFPS.rounded())) bubble=\(bubbleShown) badge=\(badgeShown) ring=\(ringShown) \(runtimeText)"
    }

    // MARK: - 构建

    private func buildBaseLayers() {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        stageLayer.masksToBounds = false
        root.addSublayer(stageLayer)

        groundShadow.type = .radial
        groundShadow.locations = [0, 0.99]
        groundShadow.startPoint = CGPoint(x: 0.5, y: 0.5)
        groundShadow.endPoint = CGPoint(x: 1, y: 1)
        groundShadow.shouldRasterize = true
        groundShadow.zPosition = 0.5
        stageLayer.addSublayer(groundShadow)

        ringLayer.fillColor = nil
        ringLayer.zPosition = 1
        stageLayer.addSublayer(ringLayer)
        ringImageLayer.contentsGravity = .resize
        ringImageLayer.opacity = 0
        ringImageLayer.zPosition = 1.1
        stageLayer.addSublayer(ringImageLayer)

        badgeLayer.zPosition = 10
        badgeLayer.name = "badge"
        badgeLayer.shadowColor = NSColor.black.cgColor
        badgeLayer.shadowOpacity = 0.3
        badgeLayer.shadowRadius = 3
        badgeLayer.shadowOffset = CGSize(width: 0, height: -2)
        badgeLayer.shouldRasterize = true
        badgeLayer.opacity = 0
        stageLayer.addSublayer(badgeLayer)

        bubbleLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        bubbleLayer.zPosition = 20
        bubbleLayer.name = "bubble"
        bubbleLayer.allowsGroupOpacity = true
        bubbleLayer.opacity = 0
        bubbleLayer.transform = CATransform3DMakeScale(0.6, 0.6, 1)
        bubbleArt.contentsGravity = .resize
        bubbleLayer.addSublayer(bubbleArt)
        stageLayer.addSublayer(bubbleLayer)
        CATransaction.commit()
    }

    private func rebuildSkin() {
        runtime?.detach()
        runtime = nil

        let stage = skin.pack.stage
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.bounds = CGRect(origin: .zero, size: stage.size.cgSize)
        stageLayer.backgroundColor = stage.background?.nsColor.cgColor
        bubbleLayer.position = CGPoint(
            x: stage.size.width / 2,
            y: stage.contentBottom + stage.contentBox.height + (skin.pack.ui?.bubble?.gap ?? 8)
        )
        CATransaction.commit()

        let runtime = PetSkinRuntime(skin: skin, parent: stageLayer)
        runtime.backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        runtime.setAnimationFPS(animationFPS)
        runtime.onInteractionFinishedWithState = { [weak self] state in
            // 交互里声明 then 时由控制器决定，这里只保证画布不闪回。
            _ = state
            self?.updateBubble()
        }
        self.runtime = runtime
        // 让“后添加 = 更靠上”的插入顺序也与 zPosition 一致，
        // `CALayer.render(in:)`（截图/导出）不会按 zPosition 排序。
        badgeLayer.removeFromSuperlayer()
        stageLayer.addSublayer(badgeLayer)
        bubbleLayer.removeFromSuperlayer()
        stageLayer.addSublayer(bubbleLayer)
        configureShadowLayer()
        layoutRing()
        bubbleCache.removeAll()
        badgeKind = ""
        badgeShown = false
        ringShown = false
    }

    private func configureShadowLayer() {
        let shadow = skin.pack.ui?.shadow
        let enabled = shadow?.enabled ?? true
        groundShadow.isHidden = !enabled
        let opacity = shadow?.opacity ?? 0.25
        groundShadow.colors = [
            NSColor.black.withAlphaComponent(opacity).cgColor,
            NSColor.black.withAlphaComponent(0).cgColor
        ]
        layoutShadow()
    }

    private func layoutShadow() {
        let stage = skin.pack.stage
        let shadow = skin.pack.ui?.shadow
        let factor = sleeping
            ? (shadow?.sleepWidthFactor ?? 1.4)
            : (shadow?.widthFactor ?? 0.7)
        let width = stage.contentBox.width * factor
        let height = shadow?.height ?? 12
        groundShadow.frame = CGRect(
            x: stage.size.width / 2 - width / 2,
            y: stage.contentBottom + (shadow?.bottom ?? -6),
            width: width,
            height: height
        )
    }

    private func layoutRing() {
        let stage = skin.pack.stage
        let ring = skin.pack.ui?.ring
        let size = ring?.box?.cgSize ?? CGSize(width: 188, height: 188)
        let center = CGPoint(
            x: stage.size.width / 2,
            y: stage.contentBottom + stage.contentBox.height * 0.45
        )
        let lineWidth = ring?.lineWidth ?? 4
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.bounds = CGRect(origin: .zero, size: size)
        ringLayer.position = center
        ringLayer.path = CGPath(
            ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
            transform: nil
        )
        ringLayer.strokeColor = (ring?.color?.nsColor ?? NSColor.systemRed).cgColor
        ringLayer.lineWidth = lineWidth
        ringLayer.opacity = 0

        ringImageLayer.bounds = CGRect(origin: .zero, size: size)
        ringImageLayer.position = center
        ringImageLayer.contentsScale = textPixelScale
        if let path = ring?.image {
            let url = skin.root.appendingPathComponent(path)
            if let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                ringImageLayer.contents = image
            }
        } else {
            ringImageLayer.contents = nil
        }
        CATransaction.commit()
    }

    private func layoutStage() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.position = CGPoint(x: bounds.midX, y: 0)
        stageLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        groundShadow.rasterizationScale = rasterScale
        badgeLayer.rasterizationScale = rasterScale
        CATransaction.commit()
        updateTrackingAreas()
    }

    private var rasterScale: CGFloat {
        (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) / max(scale, 0.1)
    }

    private var textPixelScale: CGFloat {
        (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) * max(scale, 0.1)
    }

    private func refreshScaleDependentContent() {
        bubbleCache.removeAll()
        badgeKind = ""
        updateBadgeGlyph()
        updateBubble(force: true)
    }

    // MARK: - 状态渲染

    private func render(animated: Bool, textChanged: Bool = false) {
        mode = sleeping ? .sleep : (UiMode(rawValue: view.state.rawValue) ?? .idle)
        runtime?.apply(
            state: view.state,
            sleeping: sleeping,
            textChanged: textChanged,
            animated: animated
        )
        layoutShadow()
        updateBadge(animated: animated)
        updateRing(animated: animated)
        updateBubble()
        rendered = true
        if animationsPaused {
            runtime?.setPaused(true)
            bubbleLayer.removeAllAnimations()
            badgeLayer.removeAllAnimations()
            ringLayer.removeAllAnimations()
            ringImageLayer.removeAllAnimations()
        }
    }

    // MARK: - 地面阴影

    // MARK: - 徽章

    private func updateBadge(animated: Bool) {
        let state = skin.pack.states[mode.rawValue]
        let enabled = skin.pack.ui?.badge?.enabled ?? true
        let show = enabled && (state?.badge?.show ?? (mode == .attention || mode == .done))
        let kind = state?.badge?.kind ?? mode.rawValue
        if show != badgeShown || (show && kind != badgeKind) {
            badgeShown = show
            if show {
                badgeKind = kind
                updateBadgeGlyph()
                layoutBadge()
                let name = skin.pack.ui?.badge?.enter
                    ?? state?.badge?.animation
                    ?? "badgePop"
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                badgeLayer.opacity = 1
                badgeLayer.transform = CATransform3DIdentity
                CATransaction.commit()
                if animated, let runtime, runtime.install(named: name, on: badgeLayer, key: "skin.badge") {
                } else {
                    transitionBadge(show: true, duration: animated ? 0.2 : 0)
                }
            } else {
                badgeKind = ""
                let name = skin.pack.ui?.badge?.exit ?? "badgeOut"
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                badgeLayer.opacity = 0
                badgeLayer.transform = CATransform3DMakeScale(0.0001, 0.0001, 1)
                CATransaction.commit()
                if animated, let runtime, runtime.install(named: name, on: badgeLayer, key: "skin.badge") {
                } else {
                    transitionBadge(show: false, duration: 0)
                }
            }
        }
        layoutBadge()
    }

    private func transitionBadge(show: Bool, duration: Double) {
        let to: CGFloat = show ? 1 : 0.0001
        transition(
            badgeLayer,
            keyPath: "transform.scale",
            to: to,
            duration: duration,
            timing: CSSTiming.badgePop
        )
        transition(
            badgeLayer,
            keyPath: "opacity",
            to: Float(show ? 1 : 0),
            duration: duration
        )
    }

    private func layoutBadge() {
        let stage = skin.pack.stage
        let badge = skin.pack.ui?.badge
        let size = badge?.size ?? 24
        let inset = badge?.inset ?? SkinPoint(14, 12)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badgeLayer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        badgeLayer.position = CGPoint(
            x: stage.size.width / 2 + stage.contentBox.width / 2 - inset.x,
            y: stage.contentBottom + stage.contentBox.height - inset.y
        )
        badgeLayer.cornerRadius = size / 2
        badgeLayer.shadowPath = CGPath(
            ellipseIn: CGRect(origin: .zero, size: CGSize(width: size, height: size)),
            transform: nil
        )
        CATransaction.commit()
    }

    private func updateBadgeGlyph() {
        let badge = skin.pack.ui?.badge
        let kind = badgeKind.isEmpty ? mode.rawValue : badgeKind
        let size = badge?.size ?? 24
        let key = "\(kind)-\(size)-\(textPixelScale)"
        if badgeLayer.contents == nil || key != badgeContentsKey {
            badgeContentsKey = key
            badgeLayer.contentsScale = textPixelScale
            badgeLayer.contentsGravity = .resize
            if let path = badge?.image {
                let url = skin.root.appendingPathComponent(path)
                badgeLayer.backgroundColor = nil
                badgeLayer.contents = NSImage(contentsOf: url)?.cgImage(
                    forProposedRect: nil, context: nil, hints: nil
                )
                return
            }
            let fill = badge?.fill?[kind].map(\.nsColor)
                ?? (kind == "done" ? NSColor(srgbRed: 47 / 255, green: 158 / 255, blue: 91 / 255, alpha: 1)
                    : NSColor(srgbRed: 229 / 255, green: 72 / 255, blue: 77 / 255, alpha: 1))
            badgeLayer.backgroundColor = fill.cgColor
            let symbol = badge?.symbol?[kind] ?? (kind == "done" ? "✓" : "!")
            let fontSize: CGFloat = kind == "done" ? 14 : 16
            let color = badge?.textColor?.nsColor ?? .white
            let font = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: symbol,
                attributes: [
                    .font: font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
                ]
            ))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            badgeLayer.contents = PetSkinAssets.drawImage(
                size: CGSize(width: size, height: size),
                scale: textPixelScale
            ) { context in
                let natural = font.ascender - font.descender
                let baseline = size / 2 - ((natural) / 2 + font.descender)
                context.textPosition = CGPoint(x: (size - width) / 2, y: baseline)
                CTLineDraw(line, context)
            }
        }
        badgeLayer.backgroundColor = badge?.fill?[kind]?.nsColor.cgColor
            ?? (kind == "done"
                ? NSColor(srgbRed: 47 / 255, green: 158 / 255, blue: 91 / 255, alpha: 1).cgColor
                : NSColor(srgbRed: 229 / 255, green: 72 / 255, blue: 77 / 255, alpha: 1).cgColor)
    }

    private var badgeContentsKey = ""

    // MARK: - 专注环

    private func updateRing(animated: Bool) {
        let state = skin.pack.states[mode.rawValue]
        let enabled = skin.pack.ui?.ring?.enabled ?? true
        let show = enabled && (state?.ring?.show ?? (mode == .attention))
        guard show != ringShown else { return }
        ringShown = show
        let name = state?.ring?.animation ?? skin.pack.ui?.ring?.animation ?? "pulse"
        if show {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ringLayer.opacity = 1
            ringImageLayer.opacity = skin.pack.ui?.ring?.image == nil ? 0 : 1
            CATransaction.commit()
            if let runtime {
                _ = runtime.install(named: name, on: ringLayer, key: "skin.ring")
                _ = runtime.install(named: name, on: ringImageLayer, key: "skin.ring")
            }
        } else {
            ringLayer.removeAnimation(forKey: "skin.ring")
            ringImageLayer.removeAnimation(forKey: "skin.ring")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ringLayer.opacity = 0
            ringImageLayer.opacity = 0
            CATransaction.commit()
        }
    }

    // MARK: - 气泡

    private struct BubbleRender {
        var image: CGImage?
        var size: CGSize
    }

    private struct BubbleStyle {
        var fill: NSColor
        var border: NSColor
        var radius: CGFloat
        var padding: NSEdgeInsets
        var textSize: CGFloat
        var weight: String
        var textColor: NSColor
        var subSize: CGFloat
        var subColor: NSColor
        var maxWidth: CGFloat
        var shadow: ShadowSpec
        var tail: Bool
        var image: CGImage?
        var slice: [CGFloat]
        var dotsInterval: Double
    }

    private static let bubbleArtPadding: CGFloat = 20

    private func bubbleStyle(for mode: UiMode) -> BubbleStyle {
        let bubble = skin.pack.ui?.bubble
        let perState = bubble?.perState?[mode.rawValue]
        let padding = perState?.padding ?? bubble?.padding ?? [7, 12, 8, 12]
        let defaultFill = SkinColor(hex: "#FFFFFF")!
        let defaultBorder = SkinColor(hex: "#D9DDE3")!
        let defaultText = SkinColor(hex: "#1F2328")!
        let defaultSub = SkinColor(hex: "#6B7280")!
        var image: CGImage?
        if let path = bubble?.image {
            let url = skin.root.appendingPathComponent(path)
            image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return BubbleStyle(
            fill: (perState?.fill ?? bubble?.fill ?? defaultFill).nsColor,
            border: (perState?.border ?? bubble?.border ?? defaultBorder).nsColor,
            radius: perState?.radius ?? bubble?.radius ?? 14,
            padding: NSEdgeInsets(
                top: padding.count > 0 ? padding[0] : 7,
                left: padding.count > 1 ? padding[1] : 12,
                bottom: padding.count > 2 ? padding[2] : 8,
                right: padding.count > 3 ? padding[3] : 12
            ),
            textSize: perState?.textSize ?? bubble?.text?.size ?? 13,
            weight: perState?.weight ?? bubble?.text?.weight ?? "semibold",
            textColor: (perState?.textColor ?? bubble?.text?.color ?? defaultText).nsColor,
            subSize: bubble?.sub?.size ?? 11,
            subColor: (bubble?.sub?.color ?? defaultSub).nsColor,
            maxWidth: bubble?.maxWidth ?? 216,
            shadow: bubble?.shadow ?? ShadowSpec(dy: 4, blur: 14, alpha: 0.18),
            tail: bubble?.tail?.enabled ?? true,
            image: image,
            slice: bubble?.slice ?? [16, 16, 16, 16],
            dotsInterval: bubble?.dots?.interval ?? 0.3
        )
    }

    private func bubbleAllowed() -> Bool {
        if sleeping { return false }
        if skin.pack.ui?.bubble?.enabled == false { return false }
        if let show = skin.pack.states[mode.rawValue]?.bubble?.show {
            return show
        }
        return true
    }

    private func updateBubble(force: Bool = false) {
        updateDotsTimer()
        let text = transientText ?? view.text
        let sub = transientText == nil ? view.sub : ""
        let hidden = !bubbleAllowed() || (text.isEmpty && sub.isEmpty)
        if hidden {
            if bubbleShown || force {
                showBubble(false, animated: rendered)
            }
            return
        }
        let render = bubbleRender(text: text, sub: sub)
        layoutBubble(render)
        if !bubbleShown {
            showBubble(true, animated: rendered)
        }
    }

    private func showBubble(_ show: Bool, animated: Bool) {
        bubbleShown = show
        let bubble = skin.pack.ui?.bubble
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubbleLayer.opacity = show ? 1 : 0
        bubbleLayer.transform = show ? CATransform3DIdentity : CATransform3DMakeScale(0.6, 0.6, 1)
        CATransaction.commit()
        var name = show ? (bubble?.enter ?? "bubbleIn") : (bubble?.exit ?? "bubbleOut")
        if let action = show ? skin.pack.interaction?.bubbleShow : skin.pack.interaction?.bubbleHide,
           case .name(let animation) = action.play {
            name = animation
        }
        if animated, let runtime, runtime.install(named: name, on: bubbleLayer, key: "skin.bubble") {
            return
        }
        if animated {
            transition(bubbleLayer, keyPath: "opacity", to: Float(show ? 1 : 0), duration: 0.18)
            transition(
                bubbleLayer,
                keyPath: "transform.scale",
                to: show ? 1 : 0.6,
                duration: 0.18
            )
        }
    }

    private func layoutBubble(_ render: BubbleRender) {
        let pad = Self.bubbleArtPadding
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubbleLayer.bounds = CGRect(origin: .zero, size: render.size)
        bubbleArt.frame = CGRect(
            x: -pad,
            y: -pad,
            width: render.size.width + pad * 2,
            height: render.size.height + pad * 2
        )
        bubbleArt.contentsScale = textPixelScale
        bubbleArt.contents = render.image
        CATransaction.commit()
    }

    private func bubbleRender(text rawText: String, sub: String) -> BubbleRender {
        let dots = transientText == nil && view.state == .busy && !rawText.isEmpty
        var text = rawText
        if dots, text.hasSuffix("…") { text.removeLast() }
        if dots { text += String(repeating: ".", count: dotsStep) }
        let style = bubbleStyle(for: mode)
        let key = "\(mode.rawValue)|\(text)|\(sub)|\(textPixelScale)|\(style.textSize)|\(style.textColor)"
        if let cached = bubbleCache[key] { return cached }

        let font = Self.font(size: style.textSize, weight: style.weight)
        let lineHeight = font.pointSize * 1.35
        let attributed = Self.styledText(text, size: style.textSize, weight: style.weight, color: style.textColor)
        let single = CTLineCreateWithAttributedString(attributed)
        let maxContent = Self.lineWidth(single)
        let wrapWidth = min(maxContent, style.maxWidth)
        let lines = Self.wrap(
            attributed,
            width: maxContent > style.maxWidth ? style.maxWidth : .greatestFiniteMagnitude
        )

        let subFont = NSFont.systemFont(ofSize: style.subSize)
        var subLine: CTLine?
        var subWidth: CGFloat = 0
        // Chrome renders `.sub` (11px, line-height normal) as a 16px line with PingFang SC.
        let subLineHeight: CGFloat = 16
        if !sub.isEmpty {
            let subAttributed = Self.styledText(sub, size: style.subSize, weight: "regular", color: style.subColor)
            let full = CTLineCreateWithAttributedString(subAttributed)
            if Self.lineWidth(full) > 190 {
                let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                    .font: subFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.subColor.cgColor
                ]))
                subLine = CTLineCreateTruncatedLine(full, 190, .end, ellipsis) ?? full
            } else {
                subLine = full
            }
            subWidth = min(Self.lineWidth(subLine!), 190)
        }

        let contentWidth = min(max(wrapWidth, subWidth), style.maxWidth)
        let textHeight = CGFloat(lines.count) * lineHeight
        let contentHeight = textHeight + (subLine == nil ? 0 : 2 + subLineHeight)
        let contentSize = CGSize(width: max(contentWidth, 1), height: max(contentHeight, 1))
        let textImage = PetSkinAssets.drawImage(size: contentSize, scale: textPixelScale) { context in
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
            width: contentSize.width + style.padding.left + style.padding.right + 4,
            height: contentSize.height + style.padding.top + style.padding.bottom + 4
        )
        let pad = Self.bubbleArtPadding
        let bodyRect = CGRect(x: pad, y: pad, width: size.width, height: size.height)
        let artImage = PetSkinAssets.drawImage(
            size: CGSize(width: size.width + pad * 2, height: size.height + pad * 2),
            scale: textPixelScale
        ) { context in
            let shadow = style.shadow
            Self.withShadow(
                context,
                dy: shadow.dy ?? 4,
                blur: shadow.blur ?? 14,
                color: NSColor.black.withAlphaComponent(shadow.alpha ?? 0.18),
                scale: textPixelScale
            ) {
                if let image = style.image {
                    Self.drawNineSlice(
                        image,
                        in: bodyRect,
                        insets: style.slice,
                        context: context
                    )
                } else {
                    context.addPath(CGPath(
                        roundedRect: bodyRect,
                        cornerWidth: style.radius,
                        cornerHeight: style.radius,
                        transform: nil
                    ))
                    context.setFillColor(style.fill.cgColor)
                    context.fillPath()

                    context.addPath(CGPath(
                        roundedRect: bodyRect.insetBy(dx: 1, dy: 1),
                        cornerWidth: max(style.radius - 1, 0),
                        cornerHeight: max(style.radius - 1, 0),
                        transform: nil
                    ))
                    context.setStrokeColor(style.border.cgColor)
                    context.setLineWidth(2)
                    context.strokePath()
                }
            }

            if style.tail {
                // 对应 CSS `#bubble::after`：12px 方块 + 右/下 2px 边框，bottom:-8px，旋转 45°。
                // 外框 14px，中心在气泡外沿内侧 1px；只描朝下的两条边（y 向上）。
                let center = CGPoint(x: pad + size.width / 2, y: pad + 1)
                let half: CGFloat = 7 * 2.squareRoot()
                let diamond = CGMutablePath()
                diamond.move(to: CGPoint(x: center.x, y: center.y - half))
                diamond.addLine(to: CGPoint(x: center.x + half, y: center.y))
                diamond.addLine(to: CGPoint(x: center.x, y: center.y + half))
                diamond.addLine(to: CGPoint(x: center.x - half, y: center.y))
                diamond.closeSubpath()
                context.addPath(diamond)
                context.setFillColor(style.fill.cgColor)
                context.fillPath()

                let inner = half - 2.squareRoot()
                context.setStrokeColor(style.border.cgColor)
                context.setLineWidth(2)
                context.setLineJoin(.miter)
                context.move(to: CGPoint(x: center.x - inner - 1, y: center.y + 1))
                context.addLine(to: CGPoint(x: center.x, y: center.y - inner))
                context.addLine(to: CGPoint(x: center.x + inner + 1, y: center.y + 1))
                context.strokePath()
            }

            if let textImage {
                context.draw(
                    textImage,
                    in: CGRect(
                        x: pad + 2 + style.padding.left,
                        y: pad + 2 + style.padding.bottom,
                        width: contentSize.width,
                        height: contentSize.height
                    )
                )
            }
        }
        let render = BubbleRender(image: artImage, size: size)
        if bubbleCache.count > 32 { bubbleCache.removeAll() }
        bubbleCache[key] = render
        return render
    }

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
        let interval = bubbleStyle(for: mode).dotsInterval
        let timer = Timer(timeInterval: max(interval, 0.1), repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dotsStep = (self.dotsStep + 1) % 4
            if !self.animationsPaused {
                self.layoutBubble(self.bubbleRender(text: self.view.text, sub: self.view.sub))
            }
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        dotsTimer = timer
    }

    // MARK: - 悬停 / 鼠标

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: interactiveRectInView(),
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func interactiveRectInView() -> CGRect {
        let stage = skin.pack.stage
        let scale = self.scale
        let originX = (stage.size.width - stage.contentBox.width) / 2
        return CGRect(
            x: bounds.midX + (originX - stage.size.width / 2) * scale,
            y: stage.contentBottom * scale,
            width: stage.contentBox.width * scale,
            height: stage.contentBox.height * scale
        )
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoverActive = false
        runtime?.setHover(false, duration: 0.3)
    }

    private func updateHover(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hover = containsInteractiveContent(at: point)
        guard hover != hoverActive else { return }
        hoverActive = hover
        runtime?.setHover(hover, duration: 0.3)
    }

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
              let downEvent = mouseDownEvent else { return }

        dragged = true
        dragHandedOff = true
        mouseDownEvent = nil
        mouseDownPoint = nil
        runtime?.playInteraction("dragStart")
        onDragBegan()
        window?.performDrag(with: downEvent)
        watchDragRelease()
    }

    override func mouseUp(with event: NSEvent) {
        if dragged || dragHandedOff || suppressClick {
            finishDrag()
        } else if event.clickCount >= 2 {
            if runtime?.playInteraction("doubleClick") != true {
                onClick()
            }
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
        runtime?.playInteraction("dragEnd")
        onDragEnded()
    }

    // MARK: - 过渡

    private func transition<T>(
        _ layer: CALayer,
        keyPath: String,
        to value: T,
        duration: CFTimeInterval,
        timing: CAMediaTimingFunction = CSSTiming.ease
    ) {
        let from = layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()
        guard duration > 0, let from else {
            layer.removeAnimation(forKey: "transition.\(keyPath)")
            return
        }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = value
        animation.duration = duration
        animation.timingFunction = timing
        animation.preferredFrameRateRange = CAFrameRateRange(
            minimum: 15,
            maximum: 120,
            preferred: Float(animationFPS)
        )
        layer.add(animation, forKey: "transition.\(keyPath)")
    }

    // MARK: - 绘制工具

    private static func font(size: CGFloat, weight weightName: String) -> NSFont {
        let weight: NSFont.Weight
        switch weightName.lowercased() {
        case "medium": weight = .medium
        case "semibold": weight = .semibold
        case "bold": weight = .bold
        case "heavy": weight = .heavy
        default: weight = .regular
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// Matches WebKit/Blink font fallback on macOS: characters covered by the
    /// system UI font use SF, everything else (CJK, full-width punctuation)
    /// falls back to PingFang SC at the matching weight.
    private static func styledText(
        _ text: String,
        size: CGFloat,
        weight: String,
        color: NSColor
    ) -> NSAttributedString {
        let primary = font(size: size, weight: weight)
        let fallback = pingFang(size: size, weight: weight) ?? primary
        let colorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let result = NSMutableAttributedString()
        for character in text {
            let piece = String(character)
            let utf16 = Array(piece.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
            let covered = CTFontGetGlyphsForCharacters(primary, utf16, &glyphs, utf16.count)
            result.append(NSAttributedString(string: piece, attributes: [
                .font: covered ? primary : fallback,
                colorKey: color.cgColor
            ]))
        }
        return result
    }

    private static func pingFang(size: CGFloat, weight: String) -> NSFont? {
        let name: String
        switch weight.lowercased() {
        case "medium": name = "PingFangSC-Medium"
        case "semibold", "bold", "heavy": name = "PingFangSC-Semibold"
        default: name = "PingFangSC-Regular"
        }
        return NSFont(name: name, size: size)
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

    private static func withShadow(
        _ context: CGContext,
        dy: CGFloat,
        blur: CGFloat,
        color: NSColor,
        scale: CGFloat,
        draw: () -> Void
    ) {
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -dy * scale),
            // 气泡是 CSS box-shadow：blur 半径与 CGContext 的 blur 参数一一对应。
            blur: blur * scale,
            color: color.cgColor
        )
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func drawNineSlice(
        _ image: CGImage,
        in rect: CGRect,
        insets: [CGFloat],
        context: CGContext
    ) {
        let top = insets.count > 0 ? insets[0] : 0
        let left = insets.count > 1 ? insets[1] : 0
        let bottom = insets.count > 2 ? insets[2] : 0
        let right = insets.count > 3 ? insets[3] : 0
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let xs = [0, left, width - right, width].map { $0.clamped(to: 0...width) }
        let ys = [0, bottom, height - top, height].map { $0.clamped(to: 0...height) }
        let dx = [rect.minX, rect.minX + left, rect.maxX - right, rect.maxX]
        let dy = [rect.minY, rect.minY + bottom, rect.maxY - top, rect.maxY]
        for row in 0..<3 {
            for column in 0..<3 {
                let source = CGRect(
                    x: xs[column],
                    y: ys[row],
                    width: max(xs[column + 1] - xs[column], 0),
                    height: max(ys[row + 1] - ys[row], 0)
                )
                guard source.width > 0, source.height > 0,
                      let cropped = image.cropping(to: source) else { continue }
                let destination = CGRect(
                    x: dx[column],
                    y: dy[row],
                    width: max(dx[column + 1] - dx[column], 0),
                    height: max(dy[row + 1] - dy[row], 0)
                )
                context.draw(cropped, in: destination)
            }
        }
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

