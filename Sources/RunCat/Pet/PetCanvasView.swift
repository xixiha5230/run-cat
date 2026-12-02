import AppKit
import QuartzCore

/// 按 Cat Pet 原版 HTML/CSS 的几何、配色和缓动逐项实现的 Core Animation 视图。
/// 所有持续动画都交给 Core Animation，不在主线程逐帧重绘。
final class PetCanvasView: NSView {
    private enum Metrics {
        static let baseWidth: CGFloat = 240
        static let baseHeight: CGFloat = 270
        static let petSize: CGFloat = 120
        static let stageBottom: CGFloat = 10
        static let bubbleGap: CGFloat = 8
    }

    var scale: CGFloat = 1 {
        didSet { layoutForScale() }
    }
    var sleeping = false {
        didSet { applySleeping() }
    }
    var transientText: String? {
        didSet { rebuildBubble() }
    }
    var onClick: () -> Void = {}
    var onDragChanged: (CGSize) -> Void = { _ in }
    var onDragEnded: () -> Void = {}
    var onContextMenu: () -> Void = {}

    private let stageLayer = CALayer()
    private let bubbleLayer = CALayer()
    private let bubbleBody = CALayer()
    private let bubbleTextLayer = CALayer()
    private let bubbleTail = CAShapeLayer()
    private let bubbleTailStroke = CAShapeLayer()

    private let petRoot = CALayer()
    private let shadowLayer = CAGradientLayer()
    private let ringLayer = CAShapeLayer()
    private let petWrap = CALayer()
    private let normalLayer = CALayer()
    private let doneLayer = CALayer()
    private let sleepLayer = CALayer()
    private let sweatContainer = CALayer()
    private let flowerContainer = CALayer()
    private let zzzContainer = CALayer()
    private let badgeLayer = CALayer()
    private let badgeText = CATextLayer()

    private var sweatDrops: [CALayer] = []
    private var flowers: [CALayer] = []
    private var zees: [CATextLayer] = []
    private var sweatSpecs: [(layer: CALayer, dx: CGFloat, delay: TimeInterval)] = []
    private var flowerSpecs: [(layer: CALayer, dx: CGFloat, dy: CGFloat, rotation: CGFloat, delay: TimeInterval)] = []
    private var zeeSpecs: [(layer: CATextLayer, delay: TimeInterval)] = []

    private var state: PetViewState = .idle
    private var bubbleVisible = false
    private var dotsStep = 0
    private var dotsTimer: Timer?
    private var happyResetWork: DispatchWorkItem?
    private var trackingArea: NSTrackingArea?
    private var appliedOnce = false

    private var mouseDownPoint: NSPoint?
    private var lastDragPoint: NSPoint?
    private var dragged = false
    private var imageMetricsReady = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        buildLayers()
        layoutForScale()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        layoutForScale()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHover(false)
    }

    // MARK: - Public updates

    func apply(view: PetViewState) {
        let previous = state
        state = view
        rebuildBubble()
        let retrigger = previous.state == view.state
            && previous.text != view.text
            && (view.state == .attention || view.state == .done)
        if !appliedOnce || previous.state != view.state || retrigger {
            applyPetAnimations(previousState: previous, retrigger: retrigger)
        }
        appliedOnce = true
        if previous.state != view.state && (view.state == .attention || view.state == .done) {
            animateBadge(show: true)
        } else if previous.state != view.state {
            animateBadge(show: false)
        }
    }

    func playHappy() {
        happyResetWork?.cancel()
        petWrap.removeAnimation(forKey: "state")
        runHop(on: petWrap, repeatCount: 1, duration: 0.55)
        let work = DispatchWorkItem { [weak self] in
            self?.applyPetAnimations(previousState: self?.state ?? .idle, retrigger: false)
        }
        happyResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    // MARK: - Layer construction

    private func buildLayers() {
        guard let root = layer else { return }
        stageLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        stageLayer.bounds = CGRect(x: 0, y: 0, width: Metrics.baseWidth, height: Metrics.baseHeight)
        stageLayer.masksToBounds = false
        root.addSublayer(stageLayer)

        bubbleLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        bubbleLayer.masksToBounds = false
        stageLayer.addSublayer(bubbleLayer)

        bubbleBody.cornerRadius = 14
        bubbleBody.borderWidth = 2
        bubbleBody.masksToBounds = false
        bubbleBody.shadowColor = NSColor.black.cgColor
        bubbleBody.shadowOpacity = 0.18
        bubbleBody.shadowRadius = 14
        bubbleBody.shadowOffset = CGSize(width: 0, height: -4)
        bubbleLayer.addSublayer(bubbleBody)
        bubbleLayer.addSublayer(bubbleTail)
        bubbleLayer.addSublayer(bubbleTailStroke)
        bubbleLayer.addSublayer(bubbleTextLayer)
        bubbleLayer.opacity = 0

        petRoot.anchorPoint = CGPoint(x: 0.5, y: 0)
        petRoot.bounds = CGRect(x: 0, y: 0, width: Metrics.petSize, height: Metrics.petSize)
        stageLayer.addSublayer(petRoot)

        shadowLayer.type = .radial
        shadowLayer.colors = [
            NSColor.black.withAlphaComponent(0.25).cgColor,
            NSColor.clear.cgColor
        ]
        shadowLayer.locations = [0, 1]
        shadowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        shadowLayer.endPoint = CGPoint(x: 1, y: 1)
        petRoot.addSublayer(shadowLayer)

        ringLayer.fillColor = NSColor.clear.cgColor
        ringLayer.strokeColor = hex(0xE5484D).cgColor
        ringLayer.lineWidth = 4
        ringLayer.opacity = 0
        petRoot.addSublayer(ringLayer)

        petWrap.anchorPoint = CGPoint(x: 0.5, y: 0)
        petWrap.bounds = CGRect(x: 0, y: 0, width: Metrics.petSize, height: Metrics.petSize)
        petWrap.position = CGPoint(x: Metrics.petSize / 2, y: 0)
        petRoot.addSublayer(petWrap)

        for imageLayer in [normalLayer, doneLayer, sleepLayer] {
            imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
            imageLayer.contentsGravity = .resize
            imageLayer.masksToBounds = false
            imageLayer.shadowColor = NSColor.black.cgColor
            imageLayer.shadowOpacity = 0.28
            imageLayer.shadowRadius = 6
            imageLayer.shadowOffset = CGSize(width: 0, height: -4)
            petWrap.addSublayer(imageLayer)
        }
        doneLayer.opacity = 0
        sleepLayer.opacity = 0

        sweatContainer.frame = CGRect(x: 0, y: 0, width: Metrics.petSize, height: Metrics.petSize)
        sweatContainer.opacity = 0
        petRoot.addSublayer(sweatContainer)
        buildSweat()

        flowerContainer.frame = CGRect(x: 0, y: 0, width: Metrics.petSize, height: Metrics.petSize)
        flowerContainer.opacity = 0
        petRoot.addSublayer(flowerContainer)
        buildFlowers()

        zzzContainer.frame = CGRect(x: 122, y: 84, width: 60, height: 70)
        zzzContainer.opacity = 0
        zzzContainer.masksToBounds = false
        petRoot.addSublayer(zzzContainer)
        buildZzz()

        badgeLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        badgeLayer.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        badgeLayer.position = CGPoint(x: 106, y: 108)
        badgeLayer.cornerRadius = 12
        badgeLayer.shadowColor = NSColor.black.cgColor
        badgeLayer.shadowOpacity = 0.3
        badgeLayer.shadowRadius = 6
        badgeLayer.shadowOffset = CGSize(width: 0, height: -2)
        badgeLayer.transform = CATransform3DMakeScale(0.001, 0.001, 1)
        petRoot.addSublayer(badgeLayer)

        badgeText.frame = CGRect(x: 0, y: 0, width: 24, height: 24)
        badgeText.contentsScale = 2
        badgeText.alignmentMode = .center
        badgeText.isWrapped = false
        badgeLayer.addSublayer(badgeText)

        loadPetImages()
    }

    private func loadPetImages() {
        normalLayer.contents = cgImage(PetAssets.normal)
        doneLayer.contents = cgImage(PetAssets.done)
        sleepLayer.contents = cgImage(PetAssets.sleep)
        imageMetricsReady = true
    }

    private func buildSweat() {
        let specs: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, TimeInterval)] = [
            (9, 16.2, 99, 84.6, 3, 0),
            (6, 10.8, 4.8, 63.6, -4, 0.6),
            (5, 9, 112.6, 55.8, 4, 1.2)
        ]
        for (width, height, x, y, dx, delay) in specs {
            let drop = CALayer()
            drop.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            drop.position = CGPoint(x: x + width / 2, y: y + height)
            drop.anchorPoint = CGPoint(x: 0.5, y: 1)
            drop.contents = dropletImage(width: width, height: height)
            drop.contentsScale = 2
            drop.opacity = 1
            drop.shadowColor = NSColor(calibratedRed: 0.12, green: 0.35, blue: 0.63, alpha: 1).cgColor
            drop.shadowOpacity = 0.35
            drop.shadowRadius = 1
            drop.shadowOffset = CGSize(width: 0, height: -1)
            sweatContainer.addSublayer(drop)
            sweatDrops.append(drop)
            sweatSpecs.append((drop, dx, delay))
        }
    }

    private func buildFlowers() {
        let specs: [(CGFloat, CGFloat, UInt32, CGFloat, CGFloat, CGFloat, CGFloat, TimeInterval)] = [
            (18, 75.6, 0xFF8FB1, -14, -22, -120, 0, 0),
            (15, 90.6, 0xFFD447, 14, -12, 140, 112.2, 0.4),
            (13, 116.6, 0xC7A6FF, -8, -8, 100, 31.2, 0.8),
            (16, 111.2, 0xFF9F7A, 10, -6, -90, 75.2, 1.2),
            (12, 45.6, 0xFFB3C9, -12, -10, 160, -12, 1.6),
            (14, 48.4, 0x8FD18F, 12, -10, -150, 118, 2.0)
        ]
        for (size, y, color, dx, dy, rotation, x, delay) in specs {
            let flower = CALayer()
            flower.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            flower.position = CGPoint(x: x + size / 2, y: y + size / 2)
            flower.contents = flowerImage(size: size, color: color)
            flower.contentsScale = 2
            flower.opacity = 1
            flower.shadowColor = NSColor.black.cgColor
            flower.shadowOpacity = 0.18
            flower.shadowRadius = 1
            flower.shadowOffset = CGSize(width: 0, height: -1)
            flowerContainer.addSublayer(flower)
            flowers.append(flower)
            flowerSpecs.append((flower, dx, dy, rotation, delay))
        }
    }

    private func buildZzz() {
        let letters: [(String, CGFloat, UInt32, TimeInterval)] = [
            ("z", 16, 0x8B9CF0, 0),
            ("z", 21, 0xA48BF0, 1.2),
            ("Z", 27, 0x7FB2F5, 2.4)
        ]
        for (letter, size, color, delay) in letters {
            let textLayer = CATextLayer()
            let attributed = zeeText(letter, size: size, color: color)
            let textSize = attributed.size()
            textLayer.bounds = CGRect(origin: .zero, size: textSize)
            textLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
            textLayer.position = CGPoint(x: 4 + textSize.width / 2, y: 0)
            textLayer.string = attributed
            textLayer.contentsScale = 2
            textLayer.alignmentMode = .left
            textLayer.isWrapped = false
            textLayer.opacity = 1
            zzzContainer.addSublayer(textLayer)
            zees.append(textLayer)
            zeeSpecs.append((textLayer, delay))
        }
    }

    // MARK: - Layout

    private func layoutForScale() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.position = CGPoint(x: bounds.midX, y: 0)
        stageLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        petRoot.position = CGPoint(x: Metrics.baseWidth / 2, y: Metrics.stageBottom)
        shadowLayer.frame = CGRect(x: 18, y: -6, width: 84, height: 12)
        ringLayer.frame = CGRect(x: -30, y: -36, width: 180, height: 180)
        ringLayer.path = CGPath(
            ellipseIn: CGRect(x: 0, y: 0, width: 180, height: 180),
            transform: nil
        )

        let normalSize = imageSize(PetAssets.normal, fit: CGSize(width: 120, height: 120))
        normalLayer.bounds = CGRect(origin: .zero, size: normalSize)
        normalLayer.position = CGPoint(x: 60, y: 0)

        let doneSize = imageSize(PetAssets.done, fit: CGSize(width: 120, height: 120))
        doneLayer.bounds = CGRect(origin: .zero, size: doneSize)
        doneLayer.position = CGPoint(x: 60, y: 0)

        let sleepSize = CGSize(width: 192, height: 192 * 300 / 512)
        sleepLayer.bounds = CGRect(origin: .zero, size: sleepSize)
        sleepLayer.position = CGPoint(x: 60, y: 0)
        CATransaction.commit()
        layoutBubble()
    }

    private func layoutBubble() {
        guard let content = currentBubbleContent() else {
            bubbleLayer.opacity = 0
            bubbleLayer.transform = CATransform3DMakeScale(0.6, 0.6, 1)
            bubbleVisible = false
            return
        }

        let paddingX: CGFloat = content.busy ? 10 : 12
        let paddingTop: CGFloat = content.busy ? 4 : 7
        let paddingBottom: CGFloat = content.busy ? 5 : 8
        let border: CGFloat = 2
        let width = content.image.size.width + (paddingX + border) * 2
        let height = content.image.size.height + paddingTop + paddingBottom + border * 2
        let top = Metrics.stageBottom + Metrics.petSize + Metrics.bubbleGap

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubbleLayer.transform = CATransform3DIdentity
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        bubbleLayer.position = CGPoint(x: Metrics.baseWidth / 2, y: top)
        bubbleBody.frame = bubbleLayer.bounds
        bubbleBody.backgroundColor = content.background.cgColor
        bubbleBody.borderColor = content.border.cgColor
        bubbleTextLayer.frame = CGRect(
            x: paddingX + border,
            y: paddingBottom + border,
            width: content.image.size.width,
            height: content.image.size.height
        )
        bubbleTextLayer.contents = cgImage(content.image)
        bubbleTextLayer.contentsScale = 1
        layoutTail(width: width, fill: content.background, border: content.border)
        CATransaction.commit()

        let shouldShow = true
        if shouldShow && !bubbleVisible {
            bubbleVisible = true
            bubbleLayer.transform = CATransform3DIdentity
            bubbleLayer.opacity = 1
            let scaleAnimation = CAKeyframeAnimation(keyPath: "transform.scale")
            scaleAnimation.values = [0.6, 1.0]
            scaleAnimation.keyTimes = [0, 1]
            scaleAnimation.duration = 0.18
            scaleAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            bubbleLayer.add(scaleAnimation, forKey: "appearScale")
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0
            opacity.toValue = 1
            opacity.duration = 0.18
            bubbleLayer.add(opacity, forKey: "appear")
        }
    }

    private func layoutTail(width: CGFloat, fill: NSColor, border: NSColor) {
        let cx = width / 2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: cx, y: 6.49))
        path.addLine(to: CGPoint(x: cx + 8.49, y: -2))
        path.addLine(to: CGPoint(x: cx, y: -10.49))
        path.addLine(to: CGPoint(x: cx - 8.49, y: -2))
        path.closeSubpath()
        bubbleTail.frame = CGRect(x: 0, y: 0, width: width, height: 7)
        bubbleTail.path = path
        bubbleTail.fillColor = fill.cgColor
        bubbleTail.masksToBounds = false

        let stroke = CGMutablePath()
        stroke.move(to: CGPoint(x: cx + 8.49, y: -2))
        stroke.addLine(to: CGPoint(x: cx, y: -10.49))
        stroke.addLine(to: CGPoint(x: cx - 8.49, y: -2))
        bubbleTailStroke.frame = bubbleTail.frame
        bubbleTailStroke.path = stroke
        bubbleTailStroke.fillColor = nil
        bubbleTailStroke.strokeColor = border.cgColor
        bubbleTailStroke.lineWidth = 2
        bubbleTailStroke.lineJoin = .round
        bubbleTailStroke.masksToBounds = false
    }

    // MARK: - Bubble content

    private struct BubbleContent {
        var image: NSImage
        var background: NSColor
        var border: NSColor
        var busy: Bool
    }

    private func currentBubbleContent() -> BubbleContent? {
        let transient = transientText
        var text = transient ?? state.text
        let sub = transient == nil ? state.sub : ""
        if transient == nil && state.state == .busy {
            if text.hasSuffix("…") { text.removeLast() }
            if !text.isEmpty {
                text += String(repeating: ".", count: dotsStep)
            }
        }
        if text.isEmpty && sub.isEmpty { return nil }

        let style = bubbleStyle()
        let image = makeBubbleImage(
            text: text,
            sub: sub,
            state: state.state,
            busyStyle: state.state == .busy
        )
        return BubbleContent(
            image: image,
            background: style.background,
            border: style.border,
            busy: state.state == .busy
        )
    }

    private func bubbleStyle() -> (background: NSColor, border: NSColor) {
        switch state.state {
        case .attention:
            return (hex(0xFFF5F5), hex(0xE5484D))
        case .done:
            return (.white, hex(0x2F9E5B))
        case .busy:
            return (.white, hex(0xE6E8EB))
        case .idle:
            return (.white, hex(0xD9DDE3))
        }
    }

    private func makeBubbleImage(
        text: String,
        sub: String,
        state: PetState,
        busyStyle: Bool
    ) -> NSImage {
        let textColor: NSColor
        switch state {
        case .attention: textColor = hex(0xE5484D)
        case .done: textColor = hex(0x2F9E5B)
        case .busy: textColor = hex(0x6B7280)
        case .idle: textColor = hex(0x1F2328)
        }

        let textSize: CGFloat = busyStyle ? 12 : 13
        let textWeight: NSFont.Weight = busyStyle ? .medium : .semibold
        let lineHeight: CGFloat = busyStyle ? 16.2 : 17.55
        let textFont = NSFont.systemFont(ofSize: textSize, weight: textWeight)
        let textParagraph = NSMutableParagraphStyle()
        textParagraph.alignment = .center
        textParagraph.minimumLineHeight = lineHeight
        textParagraph.maximumLineHeight = lineHeight
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: textFont,
            .foregroundColor: textColor,
            .paragraphStyle: textParagraph
        ]
        let textAttributed = NSAttributedString(string: text, attributes: textAttributes)
        let maxTextWidth: CGFloat = 216
        let textRect = textAttributed.boundingRect(
            with: CGSize(width: maxTextWidth, height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let subFont = NSFont.systemFont(ofSize: 11)
        let subParagraph = NSMutableParagraphStyle()
        subParagraph.alignment = .center
        subParagraph.lineBreakMode = .byTruncatingTail
        let subAttributes: [NSAttributedString.Key: Any] = [
            .font: subFont,
            .foregroundColor: hex(0x6B7280),
            .paragraphStyle: subParagraph
        ]
        let subAttributed = NSAttributedString(string: sub, attributes: subAttributes)
        let maxSubWidth: CGFloat = 190
        let subRect = subAttributed.boundingRect(
            with: CGSize(width: maxSubWidth, height: 100),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let contentWidth = min(
            max(ceil(textRect.width), sub.isEmpty ? 0 : min(ceil(subRect.width), maxSubWidth)),
            maxTextWidth
        )
        let textHeight = ceil(textRect.height)
        let subHeight = sub.isEmpty ? 0 : ceil(subRect.height)
        let verticalInset: CGFloat = 2
        let contentHeight = verticalInset
            + textHeight
            + (sub.isEmpty ? 0 : 2 + subHeight)
            + verticalInset

        let image = NSImage(
            size: CGSize(width: max(contentWidth, 1), height: max(contentHeight, 1)),
            flipped: true
        ) { _ in
            textAttributed.draw(
                with: CGRect(
                    x: 0,
                    y: verticalInset,
                    width: contentWidth,
                    height: textHeight
                ),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            if !sub.isEmpty {
                subAttributed.draw(
                    with: CGRect(
                        x: 0,
                        y: verticalInset + textHeight + 2,
                        width: contentWidth,
                        height: subHeight
                    ),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                )
            }
            return true
        }
        return image
    }

    private func rebuildBubble() {
        updateDotsTimer()
        guard let content = currentBubbleContent() else {
            if bubbleVisible {
                bubbleVisible = false
                let opacity = CABasicAnimation(keyPath: "opacity")
                opacity.fromValue = 1
                opacity.toValue = 0
                opacity.duration = 0.18
                bubbleLayer.add(opacity, forKey: "hide")
                let scale = CAKeyframeAnimation(keyPath: "transform.scale")
                scale.values = [1.0, 0.6]
                scale.duration = 0.18
                bubbleLayer.add(scale, forKey: "hideScale")
                bubbleLayer.opacity = 0
                bubbleLayer.transform = CATransform3DMakeScale(0.6, 0.6, 1)
            }
            return
        }
        _ = content
        layoutBubble()
    }

    private func updateDotsTimer() {
        let needsDots = state.state == .busy && transientText == nil && !state.text.isEmpty
        if !needsDots {
            dotsTimer?.invalidate()
            dotsTimer = nil
            dotsStep = 0
            return
        }
        guard dotsTimer == nil else { return }
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dotsStep = (self.dotsStep + 1) % 4
            self.layoutBubble()
        }
        RunLoop.main.add(timer, forMode: .common)
        dotsTimer = timer
    }

    // MARK: - Pet animations

    private func applySleeping() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if sleeping {
            normalLayer.opacity = 0
            doneLayer.opacity = 0
            sleepLayer.opacity = 1
            shadowLayer.frame = CGRect(x: -24, y: -6, width: 168, height: 12)
        } else {
            normalLayer.opacity = state.state == .done ? 0 : 1
            doneLayer.opacity = state.state == .done ? 1 : 0
            sleepLayer.opacity = 0
            shadowLayer.frame = CGRect(x: 18, y: -6, width: 84, height: 12)
        }
        CATransaction.commit()
        applyPetAnimations(previousState: state, retrigger: false)
    }

    private func applyPetAnimations(previousState: PetViewState, retrigger: Bool) {
        petWrap.removeAnimation(forKey: "state")
        normalLayer.removeAllAnimations()
        doneLayer.removeAllAnimations()
        sleepLayer.removeAllAnimations()
        ringLayer.removeAllAnimations()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        normalLayer.opacity = sleeping ? 0 : (state.state == .done ? 0 : 1)
        doneLayer.opacity = (sleeping || state.state != .done) ? 0 : 1
        sleepLayer.opacity = sleeping ? 1 : 0
        ringLayer.opacity = state.state == .attention ? 1 : 0
        sweatContainer.opacity = state.state == .busy ? 1 : 0
        flowerContainer.opacity = state.state == .done ? 1 : 0
        CATransaction.commit()

        updateSweat(active: state.state == .busy)
        updateFlowers(active: state.state == .done)
        updateZzz(active: sleeping)

        if sleeping {
            addBreathing(to: sleepLayer, duration: 3.6, scaleX: 1.012, scaleY: 1.045)
            return
        }

        switch state.state {
        case .idle:
            addBreathing(to: normalLayer, duration: 3.2, scaleX: 1.025, scaleY: 0.975)
        case .busy:
            addTilt(to: normalLayer)
        case .attention:
            addBreathing(to: normalLayer, duration: 3.2, scaleX: 1.025, scaleY: 0.975)
            addShake(to: petWrap)
            addRingPulse()
        case .done:
            runHop(on: petWrap, repeatCount: 3, duration: 0.6)
            addSway(to: doneLayer, delay: 1.8)
        }
        if retrigger && state.state == .attention {
            addShake(to: petWrap)
        }
        if retrigger && state.state == .done {
            runHop(on: petWrap, repeatCount: 3, duration: 0.6)
        }
    }

    private func addBreathing(
        to layer: CALayer,
        duration: CFTimeInterval,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) {
        for (keyPath, peak) in [
            ("transform.scale.x", scaleX),
            ("transform.scale.y", scaleY)
        ] {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = [1.0, peak, 1.0]
            animation.keyTimes = [0, 0.5, 1]
            animation.duration = duration
            animation.repeatCount = .infinity
            animation.timingFunctions = [
                CAMediaTimingFunction(name: .easeInEaseOut),
                CAMediaTimingFunction(name: .easeInEaseOut)
            ]
            layer.add(animation, forKey: keyPath)
        }
    }

    private func addTilt(to layer: CALayer) {
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = [
            -5 * Double.pi / 180,
            5 * Double.pi / 180,
            -5 * Double.pi / 180
        ]
        animation.keyTimes = [0, 0.5, 1]
        animation.duration = 1.4
        animation.repeatCount = .infinity
        animation.timingFunctions = [
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeInEaseOut)
        ]
        layer.add(animation, forKey: "tilt")
    }

    private func addShake(to layer: CALayer) {
        let x = CAKeyframeAnimation(keyPath: "transform.translation.x")
        x.values = [0, -7, 7, -6, 6, -4, 3, 3, 0, 0]
        x.keyTimes = [0, 0.05, 0.10, 0.15, 0.20, 0.25, 0.30, 0.35, 0.40, 1]
        x.duration = 1.3
        x.repeatCount = .infinity
        x.timingFunction = CAMediaTimingFunction(name: .linear)
        layer.add(x, forKey: "shakeX")

        let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotation.values = [0, -5, 5, -4, 4, -2, 1, 0.5, 0, 0].map {
            Double($0) * Double.pi / 180
        }
        rotation.keyTimes = x.keyTimes
        rotation.duration = 1.3
        rotation.repeatCount = .infinity
        rotation.timingFunction = CAMediaTimingFunction(name: .linear)
        layer.add(rotation, forKey: "shakeR")
    }

    private func runHop(on layer: CALayer, repeatCount: Float, duration: CFTimeInterval) {
        let y = CAKeyframeAnimation(keyPath: "transform.translation.y")
        y.values = [0, 0, -30, 0, 0]
        y.keyTimes = [0, 0.15, 0.45, 0.75, 1]
        y.duration = duration
        y.repeatCount = repeatCount
        y.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(y, forKey: "hopY")

        let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
        scaleX.values = [1, 1.08, 0.95, 1.06, 1]
        scaleX.keyTimes = y.keyTimes
        scaleX.duration = duration
        scaleX.repeatCount = repeatCount
        scaleX.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(scaleX, forKey: "hopSX")

        let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
        scaleY.values = [1, 0.9, 1.06, 0.92, 1]
        scaleY.keyTimes = y.keyTimes
        scaleY.duration = duration
        scaleY.repeatCount = repeatCount
        scaleY.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(scaleY, forKey: "hopSY")
    }

    private func addSway(to layer: CALayer, delay: CFTimeInterval) {
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = [
            -3 * Double.pi / 180,
            3 * Double.pi / 180,
            -3 * Double.pi / 180
        ]
        animation.keyTimes = [0, 0.5, 1]
        animation.duration = 2.2
        animation.repeatCount = .infinity
        animation.beginTime = CACurrentMediaTime() + delay
        animation.timingFunctions = [
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeInEaseOut)
        ]
        layer.add(animation, forKey: "sway")
    }

    private func addRingPulse() {
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.75, 1.35]
        scale.duration = 1.3
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ringLayer.add(scale, forKey: "pulseScale")

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.55, 0]
        opacity.duration = 1.3
        opacity.repeatCount = .infinity
        opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ringLayer.add(opacity, forKey: "pulseOpacity")
    }

    private func animateBadge(show: Bool) {
        badgeLayer.removeAllAnimations()
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = show ? [0, 1.18, 0.96, 1.0] : [1.0, 0.0]
        scale.keyTimes = show ? [0, 0.55, 0.8, 1] : [0, 1]
        scale.duration = show ? 0.32 : 0.2
        scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
        badgeLayer.add(scale, forKey: "badgeScale")
        badgeLayer.transform = show
            ? CATransform3DIdentity
            : CATransform3DMakeScale(0.001, 0.001, 1)
        badgeLayer.backgroundColor = state.state == .done
            ? hex(0x2F9E5B).cgColor
            : hex(0xE5484D).cgColor
        badgeText.string = NSAttributedString(
            string: state.state == .done ? "✓" : "!",
            attributes: [
                .font: NSFont.systemFont(
                    ofSize: state.state == .done ? 14 : 16,
                    weight: .heavy
                ),
                .foregroundColor: NSColor.white
            ]
        )
    }

    private func updateSweat(active: Bool) {
        for spec in sweatSpecs {
            spec.layer.removeAllAnimations()
            if active {
                animateSweat(spec.layer, dx: spec.dx, delay: spec.delay)
            }
        }
    }

    private func updateFlowers(active: Bool) {
        for spec in flowerSpecs {
            spec.layer.removeAllAnimations()
            if active {
                animateFlower(
                    spec.layer,
                    dx: spec.dx,
                    dy: spec.dy,
                    rotation: spec.rotation,
                    delay: spec.delay
                )
            }
        }
    }

    private func updateZzz(active: Bool) {
        zzzContainer.opacity = active ? 1 : 0
        for spec in zeeSpecs {
            spec.layer.removeAllAnimations()
            if active {
                animateZee(spec.layer, delay: spec.delay)
            }
        }
    }

    private func setHover(_ hovering: Bool) {
        for layer in [normalLayer, doneLayer, sleepLayer] {
            layer.shadowRadius = hovering ? 10 : 6
            layer.shadowOpacity = hovering ? 0.32 : 0.28
        }
    }

    // MARK: - Animation factories

    private func animateSweat(_ layer: CALayer, dx: CGFloat, delay: TimeInterval) {
        let translateX = CAKeyframeAnimation(keyPath: "transform.translation.x")
        translateX.values = [0, 0, 0, dx]
        translateX.keyTimes = [0, 0.18, 0.75, 1]

        let translateY = CAKeyframeAnimation(keyPath: "transform.translation.y")
        translateY.values = [2, 0, 0, -18]
        translateY.keyTimes = translateX.keyTimes

        let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
        scaleX.values = [0.3, 1, 1, 0.85]
        scaleX.keyTimes = translateX.keyTimes

        let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
        scaleY.values = [0.5, 1, 1, 1.1]
        scaleY.keyTimes = translateX.keyTimes

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0]
        opacity.keyTimes = translateX.keyTimes

        for animation in [translateX, translateY, scaleX, scaleY, opacity] as [CAKeyframeAnimation] {
            animation.duration = 1.8
            animation.repeatCount = .infinity
            animation.beginTime = CACurrentMediaTime() + delay
            animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(animation, forKey: animation.keyPath)
        }
    }

    private func animateFlower(
        _ layer: CALayer,
        dx: CGFloat,
        dy: CGFloat,
        rotation: CGFloat,
        delay: TimeInterval
    ) {
        let transform = CAKeyframeAnimation(keyPath: "transform")
        transform.values = [
            cat(CATransform3DMakeScale(0.001, 0.001, 1)),
            cat(translation(0, 0, scale: 1.15, rotation: rotation * 0.3)),
            cat(translation(0, 2, scale: 1, rotation: rotation * 0.4)),
            cat(translation(0, 2, scale: 1, rotation: rotation * 0.4)),
            cat(translation(dx, -dy, scale: 0.7, rotation: rotation))
        ]
        transform.keyTimes = [0, 0.15, 0.25, 0.75, 1]
        transform.duration = 2.4
        transform.repeatCount = .infinity
        transform.beginTime = CACurrentMediaTime() + delay
        transform.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 1, 0]
        opacity.keyTimes = [0, 0.15, 0.25, 0.75, 1]
        opacity.duration = 2.4
        opacity.repeatCount = .infinity
        opacity.beginTime = transform.beginTime
        opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)

        layer.add(transform, forKey: "bloom")
        layer.add(opacity, forKey: "bloomOpacity")
    }

    private func animateZee(_ layer: CATextLayer, delay: TimeInterval) {
        let transform = CAKeyframeAnimation(keyPath: "transform")
        transform.values = [
            cat(translation(0, 0, scale: 0.4, rotation: -10)),
            cat(translation(0, 1, scale: 0.55, rotation: -6)),
            cat(translation(14, 22, scale: 0.9, rotation: 8)),
            cat(translation(8, 42, scale: 1.1, rotation: -6)),
            cat(translation(24, 62, scale: 1.25, rotation: 12))
        ]
        transform.keyTimes = [0, 0.15, 0.4, 0.7, 1]
        transform.duration = 3.6
        transform.repeatCount = .infinity
        transform.beginTime = CACurrentMediaTime() + delay
        transform.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0.9, 0]
        opacity.keyTimes = transform.keyTimes
        opacity.duration = 3.6
        opacity.repeatCount = .infinity
        opacity.beginTime = transform.beginTime
        opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)

        layer.add(transform, forKey: "zee")
        layer.add(opacity, forKey: "zeeOpacity")
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        lastDragPoint = mouseDownPoint
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !dragged {
            let distance = hypot(point.x - start.x, point.y - start.y)
            guard distance > 3 * scale else { return }
            dragged = true
        }
        if let last = lastDragPoint {
            onDragChanged(CGSize(width: point.x - last.x, height: point.y - last.y))
        }
        lastDragPoint = point
    }

    override func mouseUp(with event: NSEvent) {
        if dragged {
            onDragEnded()
        } else {
            onClick()
        }
        mouseDownPoint = nil
        lastDragPoint = nil
        dragged = false
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu()
    }

    // MARK: - Helpers

    private func imageSize(_ image: NSImage?, fit: CGSize) -> CGSize {
        guard let image, image.size.width > 0, image.size.height > 0 else { return fit }
        let ratio = image.size.width / image.size.height
        if ratio > 1 {
            return CGSize(width: fit.width, height: fit.width / ratio)
        }
        return CGSize(width: fit.height * ratio, height: fit.height)
    }

    private func cgImage(_ image: NSImage?) -> CGImage? {
        guard let image else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func dropletImage(width: CGFloat, height: CGFloat) -> CGImage? {
        let pixelScale: CGFloat = 4
        let w = Int(width * pixelScale)
        let h = Int(height * pixelScale)
        guard let context = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: pixelScale, y: pixelScale)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: width / 2, y: 0))
        path.addCurve(
            to: CGPoint(x: width * 0.95, y: height * 0.62),
            control1: CGPoint(x: width * 0.56, y: height * 0.17),
            control2: CGPoint(x: width * 0.86, y: height * 0.39)
        )
        path.addCurve(
            to: CGPoint(x: width * 0.05, y: height * 0.62),
            control1: CGPoint(x: width * 0.95, y: height * 0.95),
            control2: CGPoint(x: width * 0.05, y: height * 0.95)
        )
        path.addCurve(
            to: CGPoint(x: width / 2, y: 0),
            control1: CGPoint(x: width * 0.14, y: height * 0.39),
            control2: CGPoint(x: width * 0.44, y: height * 0.17)
        )
        let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                hex(0xE6F7FF).cgColor,
                hex(0x93D5FF).cgColor,
                hex(0x3A9BE8).cgColor
            ] as CFArray,
            locations: [0, 0.45, 1]
        )
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(
            gradient!,
            start: CGPoint(x: 0, y: height),
            end: CGPoint(x: 0, y: 0),
            options: []
        )
        context.restoreGState()
        context.addPath(path)
        context.setStrokeColor(hex(0x2D86D1).cgColor)
        context.setLineWidth(0.5)
        context.strokePath()
        context.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        context.fillEllipse(
            in: CGRect(
                x: width * 0.28,
                y: height * 0.55,
                width: width * 0.18,
                height: height * 0.22
            )
        )
        return context.makeImage()
    }

    private func flowerImage(size: CGFloat, color: UInt32) -> CGImage? {
        let pixelScale: CGFloat = 4
        let side = Int(size * pixelScale)
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: pixelScale, y: pixelScale)
        let center = CGPoint(x: size / 2, y: size / 2)
        let petal = CGRect(
            x: center.x - size * 0.21,
            y: center.y + size * 0.02,
            width: size * 0.42,
            height: size * 0.5
        )
        context.setFillColor(hex(color).cgColor)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(0.6)
        for index in 0..<5 {
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: CGFloat(index) * .pi * 2 / 5)
            context.translateBy(x: -center.x, y: -center.y)
            context.fillEllipse(in: petal)
            context.strokeEllipse(in: petal)
            context.restoreGState()
        }
        let core = CGRect(
            x: center.x - size * 0.16,
            y: center.y - size * 0.16,
            width: size * 0.32,
            height: size * 0.32
        )
        context.setFillColor(hex(0xFFE066).cgColor)
        context.fillEllipse(in: core)
        context.setStrokeColor(hex(0xF4A62A).cgColor)
        context.strokeEllipse(in: core)
        return context.makeImage()
    }

    private func zeeText(_ letter: String, size: CGFloat, color: UInt32) -> NSAttributedString {
        let font = NSFont(name: "ChalkboardSE-Bold", size: size)
            ?? NSFont.systemFont(ofSize: size, weight: .heavy)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedRed: 0.27, green: 0.31, blue: 0.63, alpha: 0.25)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = CGSize(width: 0, height: -2)
        return NSAttributedString(
            string: letter,
            attributes: [
                .font: font,
                .foregroundColor: hex(color),
                .strokeColor: NSColor.white,
                .strokeWidth: -8.0,
                .shadow: shadow
            ]
        )
    }

    private func translation(
        _ x: CGFloat,
        _ y: CGFloat,
        scale: CGFloat,
        rotation: CGFloat
    ) -> CATransform3D {
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, x, y, 0)
        transform = CATransform3DRotate(transform, rotation * .pi / 180, 0, 0, 1)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return transform
    }

    private func cat(_ transform: CATransform3D) -> NSValue {
        NSValue(caTransform3D: transform)
    }

    private func hex(_ value: UInt32) -> NSColor {
        NSColor(
            calibratedRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}
