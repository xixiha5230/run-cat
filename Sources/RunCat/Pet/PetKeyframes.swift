import QuartzCore

/// 与 CSS `@keyframes` 语义一致的声明式动画描述，状态切换时一次性编译成 Core Animation。
///
/// 没用 SwiftUI `keyframeAnimator` / `PhaseAnimator`：它们每帧都在主线程重新求值视图，
/// 十几个元素同时运动会常驻占用 CPU。这里生成 `CAAnimationGroup` 后交给渲染服务插值，
/// 主线程零开销。
///
/// 与 CSS 对齐的规则：
/// - 缓动作用于「每一段关键帧」（CSS 规范），不是整条时间线一条曲线；
/// - transform 和 opacity 各自只在声明了它的关键帧之间插值；
/// - 坐标沿用 CSS：y 向下为正、rotate 顺时针为正，安装时换算到 Core Animation。
enum CSSTiming {
    static let ease = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
    static let easeIn = CAMediaTimingFunction(controlPoints: 0.42, 0, 1, 1)
    static let easeOut = CAMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
    static let easeInOut = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
    /// badge 的弹出：cubic-bezier(0.3, 1.6, 0.5, 1)
    static let badgePop = CAMediaTimingFunction(controlPoints: 0.3, 1.6, 0.5, 1)
}

enum RunCatAnimationRate {
    static var petFPS: Float = 60

    /// 桌宠动画保留原有动作；帧率由设置页控制。
    static var pet: CAFrameRateRange {
        let fps = min(max(petFPS, 15), 120)
        return CAFrameRateRange(minimum: 15, maximum: 120, preferred: fps)
    }

    /// 菜单栏猫本身只有十几帧，不需要 60/120Hz 合成。
    static let menuBar = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
}

/// CSS `translate(x, y) rotate(r) scale(sx, sy)`，单位 px / deg。
struct CSSTransform {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rotate: CGFloat = 0
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1

    static let identity = CSSTransform()

    static func t(
        x: CGFloat = 0,
        y: CGFloat = 0,
        rotate: CGFloat = 0,
        scale: CGFloat? = nil,
        sx: CGFloat = 1,
        sy: CGFloat = 1
    ) -> CSSTransform {
        CSSTransform(x: x, y: y, rotate: rotate, scaleX: scale ?? sx, scaleY: scale ?? sy)
    }
}

struct CSSKeyframes {
    var transform: [(CGFloat, CSSTransform)] = []
    var opacity: [(CGFloat, Float)] = []
}

struct CSSAnimation {
    var name: String
    var keyframes: CSSKeyframes
    var duration: CFTimeInterval
    var timing: CAMediaTimingFunction
    var delay: CFTimeInterval = 0
    var iterations: Float = .infinity

    /// 等价于给元素写 `animation:`；fill-mode 为 none，开始前/结束后回到图层模型值。
    func install(on layer: CALayer, key: String) {
        var tracks: [CAAnimation] = []
        if !keyframes.transform.isEmpty {
            let times = keyframes.transform.map(\.0)
            let frames = keyframes.transform.map(\.1)
            let components: [(String, CGFloat, (CSSTransform) -> CGFloat)] = [
                ("transform.translation.x", 0, { $0.x }),
                ("transform.translation.y", 0, { -$0.y }),
                ("transform.rotation.z", 0, { -$0.rotate * .pi / 180 }),
                ("transform.scale.x", 1, { max($0.scaleX, 0.0001) }),
                ("transform.scale.y", 1, { max($0.scaleY, 0.0001) })
            ]
            for (keyPath, neutral, read) in components {
                let values = frames.map(read)
                if values.allSatisfy({ abs($0 - neutral) < 0.00001 }) { continue }
                tracks.append(track(keyPath, times: times, values: values))
            }
        }
        if !keyframes.opacity.isEmpty {
            tracks.append(track(
                "opacity",
                times: keyframes.opacity.map(\.0),
                values: keyframes.opacity.map(\.1)
            ))
        }
        guard !tracks.isEmpty else { return }

        let group = CAAnimationGroup()
        group.animations = tracks
        group.preferredFrameRateRange = RunCatAnimationRate.pet
        group.duration = duration
        group.repeatCount = iterations
        if delay > 0 {
            group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        }
        layer.add(group, forKey: key)
    }

    private func track<T>(_ keyPath: String, times: [CGFloat], values: [T]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: Double($0)) }
        animation.timingFunctions = Array(repeating: timing, count: max(values.count - 1, 1))
        animation.duration = duration
        return animation
    }
}

/// Cat Pet styles.css 里的 @keyframes，逐条照抄。
enum PetKeyframes {
    static let breathe = CSSKeyframes(transform: [
        (0, .identity), (0.5, .t(sx: 1.025, sy: 0.975)), (1, .identity)
    ])

    static let tilt = CSSKeyframes(transform: [
        (0, .t(rotate: -5)), (0.5, .t(rotate: 5)), (1, .t(rotate: -5))
    ])

    static let hop = CSSKeyframes(transform: [
        (0, .identity),
        (0.15, .t(sx: 1.08, sy: 0.9)),
        (0.45, .t(y: -30, sx: 0.95, sy: 1.06)),
        (0.75, .t(sx: 1.06, sy: 0.92)),
        (1, .identity)
    ])

    static let sway = CSSKeyframes(transform: [
        (0, .t(rotate: -3)), (0.5, .t(rotate: 3)), (1, .t(rotate: -3))
    ])

    static let shake = CSSKeyframes(transform: [
        (0, .identity),
        (0.05, .t(x: -7, rotate: -5)),
        (0.10, .t(x: 7, rotate: 5)),
        (0.15, .t(x: -6, rotate: -4)),
        (0.20, .t(x: 6, rotate: 4)),
        (0.25, .t(x: -4, rotate: -2)),
        (0.30, .t(x: 3, rotate: 1)),
        (0.40, .identity),
        (1, .identity)
    ])

    static let pulse = CSSKeyframes(
        transform: [(0, .t(scale: 0.75)), (1, .t(scale: 1.35))],
        opacity: [(0, 0.55), (1, 0)]
    )

    static let sleepBreathe = CSSKeyframes(transform: [
        (0, .identity), (0.45, .t(sx: 1.012, sy: 1.045)), (1, .identity)
    ])

    static let zee = CSSKeyframes(
        transform: [
            (0, .t(rotate: -10, scale: 0.4)),
            (0.4, .t(x: 14, y: -22, rotate: 8, scale: 0.9)),
            (0.7, .t(x: 8, y: -42, rotate: -6, scale: 1.1)),
            (1, .t(x: 24, y: -62, rotate: 12, scale: 1.25))
        ],
        opacity: [(0, 0), (0.15, 1), (0.7, 0.9), (1, 0)]
    )

    static func sweat(dx: CGFloat) -> CSSKeyframes {
        CSSKeyframes(
            transform: [
                (0, .t(y: -2, sx: 0.3, sy: 0.5)),
                (0.18, .identity),
                (1, .t(x: dx, y: 18, sx: 0.85, sy: 1.1))
            ],
            opacity: [(0, 0), (0.18, 1), (0.75, 1), (1, 0)]
        )
    }

    static func bloom(dx: CGFloat, rotation: CGFloat) -> CSSKeyframes {
        CSSKeyframes(
            transform: [
                (0, .t(y: 6, scale: 0)),
                (0.15, .t(rotate: rotation * 0.3, scale: 1.15)),
                (0.25, .t(y: -2, rotate: rotation * 0.4)),
                (1, .t(x: dx, y: -30, rotate: rotation, scale: 0.7))
            ],
            opacity: [(0, 0), (0.15, 1), (0.75, 1), (1, 0)]
        )
    }
}
