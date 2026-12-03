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
