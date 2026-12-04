import AppKit
import QuartzCore

/// 把声明式皮肤包编译成 Core Animation 图层树。
///
/// 关键约束：
/// - 图层只在切换皮肤时重建一次；切换状态只替换 `contents` 和动画；
/// - 逐帧动画全部交给 `CAKeyframeAnimation`，不使用 Timer；
/// - 运行时不知道任何具体角色，只认 part / animation / effect。
final class PetSkinRuntime {
    private(set) var skin: PetSkin
    private let assets: PetSkinAssets

    let contentRoot = CALayer()
    private var parts: [String: PartNode] = [:]
    private var effects: [String: EffectNode] = [:]

    private var mode: PetState = .idle
    private var sleeping = false
    private var paused = false
    private var hovering = false

    private var stateSignature: [String: String] = [:]
    private var activeEffects = Set<String>()
    private var activeInteractionPart: String?
    private var interactionGeneration = 0
    private let interactionDelegate = InteractionDelegate()
    private var cooldowns: [String: CFTimeInterval] = [:]

    var animationFPS: Float = 60
    var onInteractionFinishedWithState: ((PetState) -> Void)?

    init(skin: PetSkin, parent: CALayer) {
        self.skin = skin
        self.assets = PetSkinAssets(root: skin.root)
        interactionDelegate.owner = self
        parent.addSublayer(contentRoot)
        build()
    }

    deinit {
        interactionDelegate.owner = nil
    }

    var pack: PetSkinPack { skin.pack }

    var layerCount: Int {
        countLayers(contentRoot)
    }

    var animationCount: Int {
        countAnimations(contentRoot)
            + parts.values.reduce(0) {
                $0 + ($1.container.animationKeys()?.count ?? 0)
                    + ($1.art.animationKeys()?.count ?? 0)
            }
    }

    /// 指针是否落在当前可见角色的真实像素上（透明区域返回 false）。
    /// 只检查 part，气泡 / 徽章由画布单独处理。
    func containsVisiblePixel(at stagePoint: CGPoint, in stageLayer: CALayer) -> Bool {
        parts.values.contains {
            $0.containsVisiblePixel(stagePoint, stageLayer: stageLayer)
        }
    }

    var frameAnimationSummary: String {
        let entries = parts.values.compactMap { node -> String? in
            let keys = (node.art.animationKeys() ?? []).filter { $0 == "skin.frames" }
            return keys.isEmpty ? nil : "\(node.id):\(keys.joined(separator: "+"))"
        }
        return entries.isEmpty ? "-" : entries.joined(separator: ",")
    }

    var interactionAnimationCount: Int {
        parts.values.filter { $0.container.animation(forKey: "skin.ix") != nil }.count
    }

    var stateAnimationSummary: String {
        parts.values
            .compactMap(\.stateFPS)
            .map { String(Int($0.rounded())) }
            .first ?? "-"
    }

    // MARK: - 构建

    private func build() {
        contentRoot.sublayers?.forEach { $0.removeFromSuperlayer() }
        parts.removeAll()
        effects.removeAll()
        stateSignature.removeAll()
        activeEffects.removeAll()

        let stage = skin.pack.stage
        contentRoot.frame = CGRect(
            x: (stage.size.width - stage.contentBox.width) / 2,
            y: stage.contentBottom,
            width: stage.contentBox.width,
            height: stage.contentBox.height
        )

        for (id, spec) in skin.pack.parts {
            let node = PartNode(id: id, spec: spec, runtime: self)
            node.build()
            parts[id] = node
        }
        // 按 z 排序后挂载：有 parent 的挂到父 part 的容器里，其余挂在 stage 上。
        // addSublayer 顺序即同级层级顺序。
        if let stageLayer = contentRoot.superlayer {
            let ordered = parts.values.sorted { lhs, rhs in
                let lz = lhs.spec.z ?? 0
                let rz = rhs.spec.z ?? 0
                return lz == rz ? lhs.id < rhs.id : lz < rz
            }
            for node in ordered {
                if let parentID = node.spec.parent, let parent = parts[parentID], parent !== node {
                    parent.container.addSublayer(node.container)
                } else {
                    stageLayer.addSublayer(node.container)
                }
            }
            // contentRoot（特效层）始终在最上面，但低于气泡/徽章。
            contentRoot.removeFromSuperlayer()
            stageLayer.addSublayer(contentRoot)
        }

        for (id, spec) in skin.pack.effects {
            let node = EffectNode(id: id, spec: spec, runtime: self)
            node.build()
            effects[id] = node
            contentRoot.addSublayer(node.container)
        }
        layoutZOrder()
    }

    private func layoutZOrder() {
        let orderedParts = parts.values.sorted { lhs, rhs in
            let lz = lhs.spec.z ?? 0
            let rz = rhs.spec.z ?? 0
            return lz == rz ? lhs.id < rhs.id : lz < rz
        }
        for node in orderedParts {
            node.container.zPosition = CGFloat(node.spec.z ?? 0)
        }
        for node in effects.values {
            node.container.zPosition = CGFloat(node.spec.z ?? 5)
        }
        contentRoot.zPosition = 4
    }

    func setAnimationFPS(_ fps: Double) {
        animationFPS = Float(min(max(fps, 15), 120))
        RunCatAnimationRate.petFPS = animationFPS
        guard !paused else { return }
        applyState(force: true)
    }

    var backingScale: CGFloat = 2 {
        didSet { assets.scale = backingScale }
    }

    // MARK: - 状态

    func apply(state: PetState, sleeping: Bool, textChanged: Bool, animated: Bool) {
        let restart = textChanged && (state == .done || state == .attention)
        let stateChanged = state != mode || sleeping != self.sleeping
        self.mode = state
        self.sleeping = sleeping
        // 与 CSS 一致：状态切换时，同名动画不重启（例如 idle → attention 的呼吸保持连续），
        // 只有动画内容变化的 part 才重装；同状态文字变化才整体重播。
        applyState(force: restart, crossfade: stateChanged || restart)
        if stateChanged, !sleeping,
           let action = skin.pack.interaction?.stateEnter?[state.rawValue] {
            _ = play(action: action, name: "stateEnter.\(state.rawValue)")
        }
    }

    private var effectiveStateKey: String {
        sleeping ? "sleep" : mode.rawValue
    }

    private func applyState(force: Bool, crossfade: Bool? = nil) {
        guard !paused else { return }
        let stateKey = effectiveStateKey
        let state = skin.pack.states[stateKey]
            ?? skin.pack.states[mode.rawValue]
            ?? skin.pack.states["idle"]

        applyPartAssets(state: state, animated: crossfade ?? force)
        applyPartAnimations(state: state, force: force)
        applyEffects(state: state)
    }

    private func applyPartAssets(state: StateSpec?, animated: Bool) {
        for (id, node) in parts {
            let override = state?.parts?[id] ?? nil
            var hidden = state?.hide?.contains(id) ?? false
            if let parts = state?.parts,
               parts.keys.contains(id),
               let value = parts[id],
               value == nil {
                hidden = true
            }
            node.apply(
                override: override,
                hidden: hidden,
                animated: animated,
                duration: state?.transition?.duration ?? 0.25
            )
        }
    }

    private func applyPartAnimations(state: StateSpec?, force: Bool) {
        var desired: [String: [PlaySpec]] = [:]
        for play in state?.play ?? [] {
            guard play.effect == nil else { continue }
            desired[play.part, default: []].append(play)
        }

        for (id, node) in parts {
            let plays = desired[id] ?? []
            let signature = plays.map {
                "\($0.animation ?? "")|\($0.delay ?? 0)|\($0.repeatCount?.caValue ?? 1)|\($0.speed ?? 1)"
            }.joined(separator: ",")
            if !force, stateSignature[id] == signature { continue }
            stateSignature[id] = signature
            node.removeStateAnimations()
            guard activeInteractionPart != id else { continue }
            for play in plays {
                guard let name = play.animation,
                      let spec = skin.pack.animations[name] else { continue }
                node.install(
                    spec: spec,
                    key: "skin.state",
                    delay: play.delay ?? 0,
                    repeatOverride: play.repeatCount,
                    speed: play.speed ?? 1
                )
            }
        }

        // 进入状态的一次性动画
        var enterByPart: [String: PlaySpec] = [:]
        for play in state?.enter ?? [] {
            guard play.effect == nil else { continue }
            enterByPart[play.part] = play
        }
        for (id, play) in enterByPart {
            guard activeInteractionPart != id,
                  let node = parts[id],
                  let name = play.animation,
                  let spec = skin.pack.animations[name] else { continue }
            node.install(
                spec: spec,
                key: "skin.enter",
                delay: play.delay ?? 0,
                repeatOverride: .count(1),
                speed: play.speed ?? 1
            )
        }
    }

    private func applyEffects(state: StateSpec?) {
        var desired = Set<String>()
        for play in state?.play ?? [] {
            if let effect = play.effect, effects[effect] != nil {
                desired.insert(effect)
                let loop = effects[effect]?.spec.loop ?? true
                effects[effect]?.activate(
                    delay: play.delay ?? 0,
                    repeatOverride: play.repeatCount ?? (loop ? .infinite : .count(1))
                )
            }
        }
        for (id, node) in effects where !desired.contains(id) {
            node.deactivate()
        }
        activeEffects = desired
    }

    // MARK: - 交互

    @discardableResult
    func playInteraction(_ name: String) -> Bool {
        guard let action = interactionAction(named: name) else { return false }
        return play(action: action, name: name)
    }

    @discardableResult
    private func play(action: InteractionAction, name: String) -> Bool {
        let now = CACurrentMediaTime()
        if let cooldown = action.cooldown, cooldown > 0,
           let last = cooldowns[name], now - last < cooldown {
            switch action.interrupt ?? "restart" {
            case "ignore", "queue":
                return false
            default:
                break
            }
        }
        cooldowns[name] = now

        let target = action.target
            ?? (parts["wrap"] != nil ? "wrap" : parts["body"] != nil ? "body" : parts.keys.sorted().first ?? "body")
        guard target != "bubble", let node = parts[target] else { return false }
        let spec: AnimationSpec
        switch action.play {
        case .name(let animation):
            guard let found = skin.pack.animations[animation] else { return false }
            spec = found
        case .inline(let inline):
            spec = inline
        }
        interactionGeneration += 1
        let generation = interactionGeneration
        activeInteractionPart = target
        node.removeStateAnimations()
        node.install(
            spec: spec,
            key: "skin.ix",
            delay: 0,
            repeatOverride: .count(1),
            speed: 1,
            durationOverride: action.duration,
            delegate: interactionDelegate
        )
        interactionDelegate.generation = generation
        interactionDelegate.actionName = name
        interactionDelegate.then = action.then
        return true
    }

    fileprivate func interactionDidFinish(generation: Int, then: String?) {
        guard generation == interactionGeneration else { return }
        let finishedPart = activeInteractionPart
        activeInteractionPart = nil
        if let finishedPart {
            stateSignature[finishedPart] = nil
        }
        applyState(force: false)
        if let then, let state = PetState(rawValue: then) {
            onInteractionFinishedWithState?(state)
        }
    }

    private func interactionAction(named name: String) -> InteractionAction? {
        guard let interaction = skin.pack.interaction else { return nil }
        switch name {
        case "hoverEnter": return interaction.hoverEnter
        case "hoverExit": return interaction.hoverExit
        case "poke": return interaction.poke
        case "doubleClick": return interaction.doubleClick
        case "dragStart": return interaction.dragStart
        case "dragEnd": return interaction.dragEnd
        case "wake": return interaction.wake
        case "bubbleShow": return interaction.bubbleShow
        case "bubbleHide": return interaction.bubbleHide
        default: return nil
        }
    }

    func stateEnterAction(_ state: PetState) -> InteractionAction? {
        skin.pack.interaction?.stateEnter?[state.rawValue]
    }

    /// 给气泡/徽章等 UI 图层安装包内动画。返回 false 表示包里没有该动画。
    @discardableResult
    func install(named name: String, on layer: CALayer, key: String) -> Bool {
        guard let spec = skin.pack.animations[name] else { return false }
        guard let group = PetSkinAnimationBuilder.group(
            spec: spec,
            durationOverride: nil,
            repeatOverride: spec.repeatCount,
            root: skin.root,
            box: skin.pack.stage.contentBox.cgSize,
            frameRate: CAFrameRateRange(minimum: 15, maximum: 120, preferred: animationFPS),
            assets: assets
        ) else { return false }
        group.beginTime = CACurrentMediaTime() + (spec.delay ?? 0)
        layer.removeAnimation(forKey: key)
        layer.add(group, forKey: key)
        return true
    }

    func detach() {
        for node in parts.values {
            node.container.removeFromSuperlayer()
        }
        contentRoot.removeFromSuperlayer()
    }

    // MARK: - 悬停

    func setHover(_ hover: Bool, duration: CFTimeInterval = 0.3) {
        guard hover != hovering else { return }
        hovering = hover
        for node in parts.values {
            node.setHover(hover, duration: duration)
        }
        if hover {
            _ = playInteraction("hoverEnter")
        } else {
            _ = playInteraction("hoverExit")
        }
    }

    // MARK: - 暂停

    func setPaused(_ paused: Bool) {
        guard paused != self.paused else { return }
        self.paused = paused
        if paused {
            for node in parts.values { node.removeAllAnimations() }
            for node in effects.values { node.deactivate() }
            stateSignature.removeAll()
        } else {
            applyState(force: true)
            for node in parts.values { node.reinstallFrameAnimations() }
        }
    }

    // MARK: - 诊断

    private func countLayers(_ layer: CALayer) -> Int {
        1 + (layer.sublayers ?? []).reduce(0) { $0 + countLayers($1) }
    }

    private func countAnimations(_ layer: CALayer) -> Int {
        (layer.animationKeys()?.count ?? 0)
            + (layer.sublayers ?? []).reduce(0) { $0 + countAnimations($1) }
    }

    fileprivate func assetFrames(
        _ asset: AssetSpec,
        box: CGSize,
        shadow: ShadowSpec?,
        brightness: CGFloat
    ) -> [CGImage] {
        assets.frames(
            asset,
            box: box,
            scale: assetsScale,
            shadow: shadow,
            brightness: brightness
        )
    }

    fileprivate var assetsScale: CGFloat {
        assets.scale
    }

    fileprivate func install(
        spec: AnimationSpec,
        on layer: CALayer,
        key: String,
        delay: Double,
        repeatOverride: RepeatSpec?,
        speed: Double,
        durationOverride: Double?,
        delegate: CAAnimationDelegate?,
        box: CGSize,
        holdFirstFrameDuringDelay: Bool = false
    ) {
        guard let group = PetSkinAnimationBuilder.group(
            spec: spec,
            durationOverride: durationOverride,
            repeatOverride: repeatOverride,
            root: skin.root,
            box: box,
            frameRate: CAFrameRateRange(minimum: 15, maximum: 120, preferred: animationFPS),
            assets: assets
        ) else { return }
        // 动画自身的 delay（CSS animation-delay）与播放处的 delay 叠加。
        group.beginTime = CACurrentMediaTime() + delay + (spec.delay ?? 0)
        group.speed = Float(min(max(speed, 0.1), 10))
        if holdFirstFrameDuringDelay {
            // 延迟期间停在第一帧，避免特效在 animation-delay 内以静止原图露出来。
            group.fillMode = group.fillMode == .forwards || group.fillMode == .both ? .both : .backwards
        }
        group.delegate = delegate
        layer.add(group, forKey: key)
    }
}

// MARK: - PartNode

private final class PartNode {
    let id: String
    let spec: PartSpec
    unowned let runtime: PetSkinRuntime
    let container = CALayer()
    let art = CALayer()
    let hoverArt = CALayer()

    private var assetKey = ""
    private var hoverKey = ""
    private var currentBox: CGSize = .zero
    private var reportedHidden = false
    private var resolvedAsset: AssetSpec?
    private var stateAnimationKeys: Set<String> = []

    init(id: String, spec: PartSpec, runtime: PetSkinRuntime) {
        self.id = id
        self.spec = spec
        self.runtime = runtime
    }

    func build() {
        container.name = "part.\(id)"
        container.masksToBounds = false
        art.masksToBounds = false
        art.contentsGravity = .resize
        art.minificationFilter = .trilinear
        hoverArt.contentsGravity = .resize
        hoverArt.minificationFilter = .trilinear
        hoverArt.opacity = 0
        container.addSublayer(art)
        if spec.hover != nil {
            container.addSublayer(hoverArt)
        }
        if spec.rasterize == true {
            container.shouldRasterize = true
        }
        if spec.blend == "plusLighter" {
            container.compositingFilter = "plusLighter"
        }
        container.opacity = Float(spec.opacity ?? 1)
        applyGeometry(box: defaultBox)
    }

    private var defaultBox: CGSize {
        spec.box?.cgSize ?? runtime.pack.stage.contentBox.cgSize
    }

    private func applyGeometry(box: CGSize) {
        currentBox = box
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let pad = PetSkinAssets.padding
        container.bounds = CGRect(origin: .zero, size: box)
        container.anchorPoint = CGPoint(
            x: spec.anchor?.x ?? 0.5,
            y: spec.anchor?.y ?? 0.5
        )
        let position = spec.position?.cgPoint ?? CGPoint(
            x: runtime.pack.stage.size.width / 2,
            y: runtime.pack.stage.contentBottom
        )
        container.position = position
        art.frame = CGRect(x: -pad, y: -pad, width: box.width + pad * 2, height: box.height + pad * 2)
        hoverArt.frame = art.frame
        let scale = runtime.assetsScale
        art.contentsScale = scale
        hoverArt.contentsScale = scale
        container.rasterizationScale = scale
        CATransaction.commit()
    }

    func apply(
        override: StatePartOverride?,
        hidden: Bool,
        animated: Bool,
        duration: Double
    ) {
        // 状态里显式写了 hidden 时以状态为准，否则用 part 默认值。
        let isHidden = hidden || (override?.hidden ?? spec.hidden ?? false)
        reportedHidden = isHidden
        let targetOpacity = isHidden ? 0 : Float(override?.opacity ?? spec.opacity ?? 1)
        if animated {
            let from = container.presentation()?.opacity ?? container.opacity
            container.opacity = targetOpacity
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = from
            animation.toValue = targetOpacity
            animation.duration = duration
            container.add(animation, forKey: "skin.fade")
        } else {
            container.opacity = targetOpacity
        }

        let box = override?.box?.cgSize ?? defaultBox
        if box != currentBox {
            applyGeometry(box: box)
            hoverKey = ""
        }
        if let position = override?.position?.cgPoint {
            container.position = position
        }

        guard let asset = override?.asset ?? spec.asset else {
            art.contents = nil
            hoverArt.contents = nil
            assetKey = ""
            hoverKey = ""
            resolvedAsset = nil
            return
        }
        resolvedAsset = asset
        let key = assetKeyString(asset)
        guard key != assetKey else { return }
        assetKey = key
        hoverKey = ""
        let frames = runtime.assetFrames(asset, box: box, shadow: spec.shadow, brightness: 1)
        setFrames(frames, asset: asset, on: art, animated: animated, duration: duration)
        if isHidden {
            art.removeAnimation(forKey: "skin.frames")
        }
        updateHoverFrames(box: box)
    }

    private func updateHoverFrames(box: CGSize) {
        guard let hover = spec.hover, let asset = resolvedAsset else { return }
        let key = assetKeyString(asset) + "|hover"
        guard key != hoverKey else { return }
        hoverKey = key
        let brightness = hover.brightness ?? 1.04
        let shadow = hover.shadow ?? spec.shadow
        let frames = runtime.assetFrames(asset, box: box, shadow: shadow, brightness: brightness)
        setFrames(frames, asset: asset, on: hoverArt, animated: false, duration: 0)
    }

    private func setFrames(
        _ frames: [CGImage],
        asset: AssetSpec,
        on layer: CALayer,
        animated: Bool,
        duration: Double
    ) {
        guard let first = frames.first else { return }
        if animated {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = duration
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(transition, forKey: "skin.fade")
        }
        layer.contents = first
        guard frames.count > 1 else {
            layer.removeAnimation(forKey: "skin.frames")
            return
        }
        let animation = setFramesAnimation(frames: frames, asset: asset, on: layer)
        if let animation { layer.add(animation, forKey: "skin.frames") }
    }

    private func setFramesAnimation(frames: [CGImage], asset: AssetSpec?, on layer: CALayer) -> CAAnimation? {
        guard let asset else { return nil }
        let fps: Double
        let loop: Bool
        switch asset {
        case .sequence(let sequence):
            fps = min(max(sequence.fps ?? 8, 1), 30)
            loop = sequence.loop ?? true
        case .sheet(let sheet):
            fps = min(max(sheet.fps ?? 8, 1), 30)
            loop = sheet.loop ?? true
        case .image:
            return nil
        }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
        animation.calculationMode = .discrete
        animation.duration = Double(frames.count) / fps
        animation.repeatCount = loop ? .infinity : 1
        animation.preferredFrameRateRange = CAFrameRateRange(
            minimum: 1,
            maximum: 30,
            preferred: Float(fps)
        )
        return animation
    }

    func setHover(_ hover: Bool, duration: CFTimeInterval) {
        guard spec.hover != nil else { return }
        let from = hoverArt.presentation()?.opacity ?? hoverArt.opacity
        let to: Float = hover ? 1 : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverArt.opacity = to
        art.opacity = 1 - to
        CATransaction.commit()
        for (layer, start, end) in [(hoverArt, from, to), (art, 1 - from, 1 - to)] {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = start
            animation.toValue = end
            animation.duration = duration
            animation.timingFunction = CSSTiming.ease
            animation.preferredFrameRateRange = CAFrameRateRange(
                minimum: 15,
                maximum: 120,
                preferred: runtime.animationFPS
            )
            layer.add(animation, forKey: "skin.hover")
            if hover, layer === hoverArt {
                guard let asset = resolvedAsset else { return }
                let frames = runtime.assetFrames(
                    asset,
                    box: currentBox,
                    shadow: spec.hover?.shadow ?? spec.shadow,
                    brightness: spec.hover?.brightness ?? 1.04
                )
                if let animation = setFramesAnimation(frames: frames, asset: asset, on: layer), frames.count > 1 {
                    layer.add(animation, forKey: "skin.frames")
                }
            } else if !hover, layer === hoverArt {
                hoverArt.removeAnimation(forKey: "skin.frames")
            }
        }
    }

    func removeStateAnimations() {
        for key in stateAnimationKeys {
            container.removeAnimation(forKey: key)
        }
        stateAnimationKeys.removeAll()
        container.removeAnimation(forKey: "skin.enter")
    }

    func removeAllAnimations() {
        for key in container.animationKeys() ?? [] {
            container.removeAnimation(forKey: key)
        }
        for key in art.animationKeys() ?? [] {
            art.removeAnimation(forKey: key)
        }
        for key in hoverArt.animationKeys() ?? [] {
            hoverArt.removeAnimation(forKey: key)
        }
    }

    func containsVisiblePixel(_ stagePoint: CGPoint, stageLayer: CALayer) -> Bool {
        guard !reportedHidden else { return false }
        let opacity = container.presentation()?.opacity ?? container.opacity
        guard opacity > 0.05 else { return false }
        guard let local = LayerHitTesting.convert(stagePoint, from: stageLayer, to: container) else {
            return false
        }
        guard container.bounds.contains(local) else { return false }
        guard let artPoint = LayerHitTesting.convert(local, from: container, to: art),
              art.bounds.width > 0,
              art.bounds.height > 0 else { return false }
        let u = (artPoint.x - art.bounds.minX) / art.bounds.width
        let v = (artPoint.y - art.bounds.minY) / art.bounds.height
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return false }
        let visibleLayer = hoverArt.opacity > 0.5 ? hoverArt : art
        guard let image = visibleLayer.cgImageContents,
              let mask = AlphaHitMaskCache.mask(for: image) else { return false }
        return mask.contains(u: u, v: v)
    }

    /// 暂停恢复后重新挂上逐帧动画（静态素材不需要）。
    func reinstallFrameAnimations() {
        guard !reportedHidden else { return }
        guard let asset = resolvedAsset else { return }
        let frames = runtime.assetFrames(asset, box: currentBox, shadow: spec.shadow, brightness: 1)
        if frames.count > 1, let animation = setFramesAnimation(frames: frames, asset: asset, on: art) {
            art.add(animation, forKey: "skin.frames")
        }
        guard let hover = spec.hover else { return }
        let hoverFrames = runtime.assetFrames(
            asset,
            box: currentBox,
            shadow: hover.shadow ?? spec.shadow,
            brightness: hover.brightness ?? 1.04
        )
        if hoverFrames.count > 1,
           let animation = setFramesAnimation(frames: hoverFrames, asset: asset, on: hoverArt) {
            hoverArt.add(animation, forKey: "skin.frames")
        }
    }

    var stateFPS: Float? {
        for key in container.animationKeys() ?? [] where key.hasPrefix("skin.state") {
            if let group = container.animation(forKey: key) as? CAAnimationGroup {
                return group.preferredFrameRateRange.preferred
            }
        }
        return nil
    }

    func install(
        spec: AnimationSpec,
        key: String,
        delay: Double,
        repeatOverride: RepeatSpec?,
        speed: Double,
        durationOverride: Double? = nil,
        delegate: CAAnimationDelegate? = nil
    ) {
        let resolvedKey: String
        if key == "skin.state" {
            resolvedKey = "skin.state.\(stateAnimationKeys.count)"
            stateAnimationKeys.insert(resolvedKey)
        } else {
            resolvedKey = key
            container.removeAnimation(forKey: key)
        }
        runtime.install(
            spec: spec,
            on: container,
            key: resolvedKey,
            delay: delay,
            repeatOverride: repeatOverride,
            speed: speed,
            durationOverride: durationOverride,
            delegate: delegate,
            box: currentBox
        )
    }

    private func assetKeyString(_ asset: AssetSpec) -> String {
        switch asset {
        case .image(let path): return "i:\(path)"
        case .sequence(let sequence): return "s:\(sequence.files.joined(separator: "|"))@\(sequence.fps ?? 8)"
        case .sheet(let sheet): return "h:\(sheet.file)@\(sheet.count)@\(sheet.fps ?? 8)"
        }
    }
}

// MARK: - EffectNode

private final class EffectNode {
    let id: String
    let spec: EffectSpec
    unowned let runtime: PetSkinRuntime
    let container = CALayer()
    private var instances: [(layer: CALayer, asset: AssetSpec?, delay: Double, opacity: Float)] = []
    private var instanceFrames: [[CGImage]] = []
    private var active = false

    init(id: String, spec: EffectSpec, runtime: PetSkinRuntime) {
        self.id = id
        self.spec = spec
        self.runtime = runtime
    }

    func build() {
        container.name = "effect.\(id)"
        container.masksToBounds = false
        for instance in spec.instances {
            let layer = CALayer()
            let asset = instance.asset ?? spec.sprite
            let box = instance.box?.cgSize ?? spec.box?.cgSize ?? CGSize(width: 12, height: 12)
            let scale = max(instance.scale ?? 1, 0.01)
            // 渲染出的帧四周带 `PetSkinAssets.padding` 透明边（给阴影留位），
            // 图层要按带边尺寸摆放，否则整张图会被压进 box 里、特效缩小一圈。
            let size = CGSize(width: box.width * scale, height: box.height * scale)
            let pad = PetSkinAssets.padding * scale
            let anchor = CGPoint(
                x: instance.anchor?.x ?? spec.anchor?.x ?? 0.5,
                y: instance.anchor?.y ?? spec.anchor?.y ?? 0.5
            )
            layer.bounds = CGRect(
                origin: .zero,
                size: CGSize(width: size.width + pad * 2, height: size.height + pad * 2)
            )
            layer.anchorPoint = CGPoint(
                x: (pad + anchor.x * size.width) / layer.bounds.width,
                y: (pad + anchor.y * size.height) / layer.bounds.height
            )
            let position = instance.position?.cgPoint ?? .zero
            layer.position = position
            layer.opacity = 0
            layer.contentsScale = runtime.assetsScale
            layer.contentsGravity = .resize
            layer.minificationFilter = .trilinear
            if let asset {
                let frames = runtime.assetFrames(asset, box: box, shadow: nil, brightness: 1)
                instanceFrames.append(frames)
                layer.contents = frames.first
            } else {
                instanceFrames.append([])
            }
            container.addSublayer(layer)
            instances.append((layer, asset, instance.delay ?? 0, Float(instance.opacity ?? 1)))
        }
    }

    private func framesAnimation(frames: [CGImage], asset: AssetSpec) -> CAAnimation? {
        let fps: Double
        switch asset {
        case .sequence(let sequence): fps = sequence.fps ?? 8
        case .sheet(let sheet): fps = sheet.fps ?? 8
        default: return nil
        }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
        animation.calculationMode = .discrete
        animation.duration = Double(frames.count) / max(fps, 1)
        animation.repeatCount = .infinity
        return animation
    }

    func activate(delay: Double, repeatOverride: RepeatSpec?) {
        guard !active else { return }
        active = true
        for (index, instance) in instances.enumerated() {
            instance.layer.opacity = instance.opacity
            let frames = index < instanceFrames.count ? instanceFrames[index] : []
            if frames.count > 1,
               let asset = instance.asset ?? spec.sprite,
               let animation = framesAnimation(frames: frames, asset: asset) {
                instance.layer.add(animation, forKey: "skin.effect.frames")
            }
            guard let animation = animationSpec else { continue }
            runtime.install(
                spec: animation,
                on: instance.layer,
                key: "skin.effect",
                delay: delay + instance.delay,
                repeatOverride: repeatOverride ?? .infinite,
                speed: 1,
                durationOverride: nil,
                delegate: nil,
                box: CGSize(
                    width: instance.layer.bounds.width - PetSkinAssets.padding * 2,
                    height: instance.layer.bounds.height - PetSkinAssets.padding * 2
                ),
                holdFirstFrameDuringDelay: true
            )
        }
    }

    func deactivate() {
        guard active else { return }
        active = false
        for instance in instances {
            instance.layer.removeAnimation(forKey: "skin.effect")
            instance.layer.removeAnimation(forKey: "skin.effect.frames")
            instance.layer.opacity = 0
        }
    }

    private var animationSpec: AnimationSpec? {
        if let inline = spec.animationSpec { return inline }
        guard let name = spec.animation else { return nil }
        return runtime.pack.animations[name]
    }
}

// MARK: - 动画编译

enum PetSkinAnimationBuilder {
    static func group(
        spec: AnimationSpec,
        durationOverride: Double?,
        repeatOverride: RepeatSpec?,
        root: URL,
        box: CGSize,
        frameRate: CAFrameRateRange,
        assets: PetSkinAssets
    ) -> CAAnimationGroup? {
        var tracks: [CAAnimation] = []
        let duration = durationOverride ?? spec.duration
        let repeatCount = (repeatOverride ?? spec.repeatCount ?? .count(1)).caValue
        let easingNames = spec.keyframeEasing

        for track in spec.tracks {
            let times = track.keys.map { NSNumber(value: $0.time) }
            switch track.property {
            case "translate":
                let xs = track.keys.map { $0.numbers.first ?? 0 }
                let ys = track.keys.map { $0.numbers.count > 1 ? $0.numbers[1] : 0 }
                if xs.contains(where: { abs($0) > 0.0001 }) {
                    tracks.append(keyframe(
                        "transform.translation.x",
                        times: times,
                        values: xs,
                        duration: duration,
                        easing: easingNames ?? Array(repeating: spec.easing, count: max(times.count - 1, 1))
                    ))
                }
                if ys.contains(where: { abs($0) > 0.0001 }) {
                    tracks.append(keyframe(
                        "transform.translation.y",
                        times: times,
                        values: ys,
                        duration: duration,
                        easing: easingNames ?? Array(repeating: spec.easing, count: max(times.count - 1, 1))
                    ))
                }
            case "scale":
                let xs = track.keys.map { $0.numbers.first ?? 1 }
                let ys = track.keys.map { $0.numbers.count > 1 ? $0.numbers[1] : ($0.numbers.first ?? 1) }
                if xs.contains(where: { abs($0 - 1) > 0.0001 }) {
                    tracks.append(keyframe(
                        "transform.scale.x",
                        times: times,
                        values: xs,
                        duration: duration,
                        easing: easingNames ?? Array(repeating: spec.easing, count: max(times.count - 1, 1))
                    ))
                }
                if ys.contains(where: { abs($0 - 1) > 0.0001 }) {
                    tracks.append(keyframe(
                        "transform.scale.y",
                        times: times,
                        values: ys,
                        duration: duration,
                        easing: easingNames ?? Array(repeating: spec.easing, count: max(times.count - 1, 1))
                    ))
                }
            case "rotate":
                let values = track.keys.map { -($0.numbers.first ?? 0) }
                if values.contains(where: { abs($0) > 0.0001 }) {
                    let radians = values.map { $0 * .pi / 180 }
                    tracks.append(keyframe(
                        "transform.rotation.z",
                        times: times,
                        values: radians,
                        duration: duration,
                        easing: easingNames ?? Array(repeating: spec.easing, count: max(times.count - 1, 1))
                    ))
                }
            case "opacity":
                let values = track.keys.map { $0.numbers.first ?? 1 }
                tracks.append(keyframe(
                    "opacity",
                    times: times,
                    values: values,
                    duration: duration,
                    easing: easingNames ?? Array(repeating: spec.easing, count: max(times.count - 1, 1))
                ))
            case "contents":
                var images: [CGImage] = []
                for key in track.keys {
                    guard let file = key.file else { continue }
                    let url = root.appendingPathComponent(file)
                    if let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                       let rendered = assets.render(image, box: box, shadow: nil, brightness: 1) {
                        images.append(rendered)
                    }
                }
                guard images.count == track.keys.count, !images.isEmpty else { break }
                let animation = CAKeyframeAnimation(keyPath: "contents")
                animation.values = images
                animation.keyTimes = times
                animation.calculationMode = .discrete
                animation.duration = duration
                tracks.append(animation)
            case "contentsRect":
                let values = track.keys.compactMap { key -> NSValue? in
                    guard key.numbers.count >= 4 else { return nil }
                    return NSValue(rect: NSRect(
                        x: key.numbers[0],
                        y: key.numbers[1],
                        width: key.numbers[2],
                        height: key.numbers[3]
                    ))
                }
                guard values.count == track.keys.count, !values.isEmpty else { break }
                let animation = CAKeyframeAnimation(keyPath: "contentsRect")
                animation.values = values
                animation.keyTimes = times
                animation.calculationMode = .discrete
                animation.duration = duration
                tracks.append(animation)
            default:
                break
            }
        }
        guard !tracks.isEmpty else { return nil }
        let group = CAAnimationGroup()
        group.animations = tracks
        group.duration = duration
        group.repeatCount = repeatCount
        group.autoreverses = spec.autoreverse ?? false
        group.fillMode = fillMode(spec.fillMode)
        group.isRemovedOnCompletion = (spec.fillMode == nil || spec.fillMode == "none")
        group.preferredFrameRateRange = frameRate
        return group
    }

    private static func keyframe<T>(
        _ keyPath: String,
        times: [NSNumber],
        values: [T],
        duration: Double,
        easing: [String?]
    ) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times
        animation.duration = duration
        if easing.contains(where: { ($0 ?? "").lowercased().hasPrefix("steps") }) {
            animation.calculationMode = .discrete
            return animation
        }
        let functions = easing.map { timing($0) }
        if functions.count == max(values.count - 1, 1) {
            animation.timingFunctions = functions
        } else if let first = functions.first {
            animation.timingFunctions = Array(repeating: first, count: max(values.count - 1, 1))
        }
        return animation
    }

    static func timing(_ name: String?) -> CAMediaTimingFunction {
        let value = (name ?? "ease").lowercased()
        switch value {
        case "linear": return CAMediaTimingFunction(name: .linear)
        case "ease-in": return CAMediaTimingFunction(name: .easeIn)
        case "ease-out": return CAMediaTimingFunction(name: .easeOut)
        case "ease-in-out": return CAMediaTimingFunction(name: .easeInEaseOut)
        case "ease": return CAMediaTimingFunction(name: .default)
        case let value where value.hasPrefix("cubic-bezier"):
            let numbers = value
                .trimmingCharacters(in: CharacterSet(charactersIn: "cubic-bezier() "))
                .split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if numbers.count == 4 {
                return CAMediaTimingFunction(
                    controlPoints: Float(numbers[0]),
                    Float(numbers[1]),
                    Float(numbers[2]),
                    Float(numbers[3])
                )
            }
            return CAMediaTimingFunction(name: .default)
        default:
            return CAMediaTimingFunction(name: .default)
        }
    }

    private static func fillMode(_ raw: String?) -> CAMediaTimingFillMode {
        switch raw {
        case "forwards": return .forwards
        case "backwards": return .backwards
        case "both": return .both
        default: return .removed
        }
    }
}

private final class InteractionDelegate: NSObject, CAAnimationDelegate {
    weak var owner: PetSkinRuntime?
    var generation = 0
    var actionName = ""
    var then: String?

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        guard flag, let owner else { return }
        let generation = generation
        let then = then
        DispatchQueue.main.async {
            owner.interactionDidFinish(generation: generation, then: then)
        }
    }
}

// MARK: - 素材缓存 / 渲染

final class PetSkinAssets {
    /// 预渲染画布四周留白：要容纳 hover 时 drop-shadow(0 6px 10px) 的模糊范围。
    static let padding: CGFloat = 32

    private let root: URL
    private var cache: [String: [CGImage]] = [:]
    var scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2 {
        didSet {
            if abs(scale - oldValue) > 0.01 {
                cache.removeAll(keepingCapacity: true)
            }
        }
    }

    init(root: URL) {
        self.root = root
    }

    func frames(
        _ asset: AssetSpec,
        box: CGSize,
        scale: CGFloat,
        shadow: ShadowSpec?,
        brightness: CGFloat
    ) -> [CGImage] {
        let key = Self.key(asset, box: box, scale: scale, shadow: shadow, brightness: brightness, root: root)
        if let cached = cache[key] { return cached }
        let images = load(asset, box: box, scale: scale, shadow: shadow, brightness: brightness)
        if cache.count > 256 { cache.removeAll(keepingCapacity: true) }
        cache[key] = images
        return images
    }

    func render(
        _ source: CGImage,
        box: CGSize,
        shadow: ShadowSpec?,
        brightness: CGFloat
    ) -> CGImage? {
        Self.render(
            source,
            box: box,
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            shadow: shadow,
            brightness: brightness
        )
    }

    private func load(
        _ asset: AssetSpec,
        box: CGSize,
        scale: CGFloat,
        shadow: ShadowSpec?,
        brightness: CGFloat
    ) -> [CGImage] {
        switch asset {
        case .image(let path):
            guard let image = decode(path) else { return [] }
            guard let rendered = Self.render(image, box: box, scale: scale, shadow: shadow, brightness: brightness) else {
                return []
            }
            return [rendered]
        case .sequence(let sequence):
            return sequence.files.compactMap { path -> CGImage? in
                guard let image = decode(path) else { return nil }
                return Self.render(image, box: box, scale: scale, shadow: shadow, brightness: brightness)
            }
        case .sheet(let sheet):
            guard let image = decode(sheet.file) else { return [] }
            let frameWidth = max(Int(sheet.frameSize.width), 1)
            let frameHeight = max(Int(sheet.frameSize.height), 1)
            let horizontal = (sheet.direction ?? "horizontal") != "vertical"
            var frames: [CGImage] = []
            for index in 0..<max(sheet.count, 0) {
                let x = horizontal ? index * frameWidth : 0
                let y = horizontal ? 0 : index * frameHeight
                let rect = CGRect(x: x, y: y, width: frameWidth, height: frameHeight)
                guard let cropped = image.cropping(to: rect) else { continue }
                if let rendered = Self.render(cropped, box: box, scale: scale, shadow: shadow, brightness: brightness) {
                    frames.append(rendered)
                }
            }
            return frames
        }
    }

    private func decode(_ path: String) -> CGImage? {
        let url = root.appendingPathComponent(path)
        guard let image = NSImage(contentsOf: url) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func render(
        _ source: CGImage,
        box: CGSize,
        scale: CGFloat,
        shadow: ShadowSpec?,
        brightness: CGFloat
    ) -> CGImage? {
        let pad = padding
        let canvas = CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
        let pixelScale = max(scale, 1)
        let ratio = CGFloat(source.width) / max(CGFloat(source.height), 1)
        var fitted = CGSize(width: box.width, height: box.width / ratio)
        if fitted.height > box.height {
            fitted = CGSize(width: box.height * ratio, height: box.height)
        }
        let rect = CGRect(
            x: pad + (box.width - fitted.width) / 2,
            y: pad,
            width: fitted.width,
            height: fitted.height
        )
        return drawImage(size: canvas, scale: pixelScale) { context in
            let draw = {
                context.draw(source, in: rect)
                if brightness > 1 {
                    context.saveGState()
                    context.setBlendMode(.plusLighter)
                    context.setAlpha(brightness - 1)
                    context.draw(source, in: rect)
                    context.restoreGState()
                }
            }
            if let shadow {
                let color = NSColor.black.withAlphaComponent(shadow.alpha ?? 0.28)
                context.saveGState()
                // skin.json 的 blur 沿用 CSS 的 blur 半径语义；同样的扩散范围，
                // CGContext.setShadow 的 blur 约为 CSS 值的 2 倍（对照 Chrome 实测）。
                context.setShadow(
                    offset: CGSize(width: 0, height: -(shadow.dy ?? 4) * pixelScale),
                    blur: (shadow.blur ?? 6) * 2 * pixelScale,
                    color: color.cgColor
                )
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                draw()
                context.endTransparencyLayer()
                context.restoreGState()
            } else {
                draw()
            }
        }
    }

    static func drawImage(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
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

    private static func key(
        _ asset: AssetSpec,
        box: CGSize,
        scale: CGFloat,
        shadow: ShadowSpec?,
        brightness: CGFloat,
        root: URL
    ) -> String {
        let assetKey: String
        switch asset {
        case .image(let path): assetKey = "i:\(path)"
        case .sequence(let sequence): assetKey = "s:\(sequence.files.joined(separator: "|"))"
        case .sheet(let sheet): assetKey = "h:\(sheet.file):\(sheet.count):\(sheet.frameSize.width)x\(sheet.frameSize.height)"
        }
        let shadowKey = shadow.map { "\($0.dy ?? 4),\($0.blur ?? 6),\($0.alpha ?? 0.28)" } ?? "-"
        return "\(root.path)|\(assetKey)|\(box.width)x\(box.height)|\(scale)|\(shadowKey)|\(brightness)"
    }
}
