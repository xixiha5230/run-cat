import Combine
import Foundation
import ServiceManagement

@MainActor
final class Preferences: ObservableObject {
    enum SpeedMode: String, CaseIterable, Identifiable {
        case followCPU
        case fixed

        var id: String { rawValue }
        var title: String {
            switch self {
            case .followCPU: return "跟随 CPU"
            case .fixed: return "固定速度"
            }
        }
    }

    private enum Keys {
        static let showCPU = "showCPUInMenuBar"
        static let speedMode = "speedMode"
        static let fixedLoad = "fixedLoad"
        static let speedMultiplier = "speedMultiplier"
        static let style = "catStyle"
        static let useCustomFrames = "useCustomFrames"
        static let refreshInterval = "refreshInterval"
    }

    private let defaults: UserDefaults

    @Published var showCPUInMenuBar: Bool {
        didSet { defaults.set(showCPUInMenuBar, forKey: Keys.showCPU) }
    }

    @Published var speedMode: SpeedMode {
        didSet { defaults.set(speedMode.rawValue, forKey: Keys.speedMode) }
    }

    /// 固定速度模式下模拟的 CPU 负载（0...100）
    @Published var fixedLoad: Double {
        didSet { defaults.set(fixedLoad, forKey: Keys.fixedLoad) }
    }

    @Published var speedMultiplier: Double {
        didSet { defaults.set(speedMultiplier, forKey: Keys.speedMultiplier) }
    }

    @Published var style: CatStyle {
        didSet { defaults.set(style.rawValue, forKey: Keys.style) }
    }

    @Published var useCustomFrames: Bool {
        didSet { defaults.set(useCustomFrames, forKey: Keys.useCustomFrames) }
    }

    @Published var refreshInterval: Double {
        didSet { defaults.set(refreshInterval, forKey: Keys.refreshInterval) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.showCPUInMenuBar = defaults.bool(forKey: Keys.showCPU)
        self.speedMode = SpeedMode(rawValue: defaults.string(forKey: Keys.speedMode) ?? "") ?? .followCPU
        self.fixedLoad = defaults.object(forKey: Keys.fixedLoad) as? Double ?? 45
        self.speedMultiplier = defaults.object(forKey: Keys.speedMultiplier) as? Double ?? 1
        self.style = CatStyle(storedValue: defaults.string(forKey: Keys.style) ?? "") ?? .classic
        self.useCustomFrames = defaults.bool(forKey: Keys.useCustomFrames)
        let interval = defaults.object(forKey: Keys.refreshInterval) as? Double ?? 1
        self.refreshInterval = interval > 0 ? interval : 1
    }

    var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// 统一的跑步节奏：负载 0% 时慢走，100% 时狂奔，再乘以用户倍率。
    static func frameInterval(load: Double, multiplier: Double) -> TimeInterval {
        let ratio = min(max(load, 0), 100) / 100
        // 0% → 0.28s（约 3.6 帧/秒，慢走）；100% → 0.018s（约 55 帧/秒，冲刺）。
        // 最高限制为 30 帧/秒：菜单栏再快只会增加 WindowServer 的合成负担。
        let base = 0.28 - 0.262 * ratio
        return max(1.0 / 30.0, base / max(multiplier, 0.1))
    }

    func effectiveLoad(cpu: Double) -> Double {
        speedMode == .followCPU ? cpu : fixedLoad
    }

    func frameInterval(cpu: Double) -> TimeInterval {
        Self.frameInterval(load: effectiveLoad(cpu: cpu), multiplier: speedMultiplier)
    }

    /// 返回错误描述；nil 表示成功
    func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            if !enabled && SMAppService.mainApp.status != .enabled {
                return nil
            }
            return error.localizedDescription
        }
    }
}
