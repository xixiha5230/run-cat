import Combine
import Foundation

@MainActor
final class PetPreferences: ObservableObject {
    private enum Keys {
        static let enabled = "petEnabled"
        static let scale = "petScale"
        static let sleepAfter = "petSleepAfterSeconds"
        static let muted = "petMuted"
        static let animationFPS = "petAnimationFPS"
        static let skinID = "petSkinID"
        static let x = "petX"
        static let y = "petY"
    }

    private let defaults: UserDefaults

    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled) }
    }

    @Published var scale: Double {
        didSet { defaults.set(scale, forKey: Keys.scale) }
    }

    @Published var sleepAfterSeconds: Double {
        didSet { defaults.set(sleepAfterSeconds, forKey: Keys.sleepAfter) }
    }

    @Published var muted: Bool {
        didSet { defaults.set(muted, forKey: Keys.muted) }
    }

    @Published var animationFPS: Double {
        didSet { defaults.set(animationFPS, forKey: Keys.animationFPS) }
    }

    @Published var skinID: String {
        didSet { defaults.set(skinID, forKey: Keys.skinID) }
    }

    @Published var x: Double?
    @Published var y: Double?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let imported = Self.importCatPetConfigIfNeeded(defaults: defaults)
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        let storedScale = Self.clampScale(defaults.object(forKey: Keys.scale) as? Double ?? imported.scale)
        // 调试/截图对照用：只影响本次进程，不写回偏好（didSet 在 init 内不触发）。
        if let override = ProcessInfo.processInfo.environment["RUNCAT_PET_SCALE"].flatMap(Double.init) {
            scale = Self.clampScale(override)
        } else {
            scale = storedScale
        }
        sleepAfterSeconds = max(
            0,
            defaults.object(forKey: Keys.sleepAfter) as? Double ?? imported.sleepAfterSeconds
        )
        muted = defaults.object(forKey: Keys.muted) as? Bool ?? imported.muted
        animationFPS = Self.clampFPS(defaults.object(forKey: Keys.animationFPS) as? Double ?? 60)
        skinID = defaults.string(forKey: Keys.skinID) ?? PetSkinLoader.builtinID
        if let override = ProcessInfo.processInfo.environment["RUNCAT_PET_SKIN"],
           !override.isEmpty {
            skinID = override
        }
        x = defaults.object(forKey: Keys.x) as? Double ?? imported.x
        y = defaults.object(forKey: Keys.y) as? Double ?? imported.y

        if defaults.object(forKey: Keys.scale) == nil {
            defaults.set(storedScale, forKey: Keys.scale)
        }
        if defaults.object(forKey: Keys.sleepAfter) == nil {
            defaults.set(sleepAfterSeconds, forKey: Keys.sleepAfter)
        }
        if defaults.object(forKey: Keys.muted) == nil {
            defaults.set(muted, forKey: Keys.muted)
        }
        if defaults.object(forKey: Keys.animationFPS) == nil {
            defaults.set(animationFPS, forKey: Keys.animationFPS)
        }
        if defaults.object(forKey: Keys.skinID) == nil {
            defaults.set(skinID, forKey: Keys.skinID)
        }
        if let x { defaults.set(x, forKey: Keys.x) }
        if let y { defaults.set(y, forKey: Keys.y) }
    }

    func setPosition(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
        defaults.set(x, forKey: Keys.x)
        defaults.set(y, forKey: Keys.y)
    }

    static func clampScale(_ value: Double) -> Double {
        min(max(value, 0.2), 2.0)
    }

    static func clampFPS(_ value: Double) -> Double {
        min(max(value, 15), 120)
    }

    private struct ImportedConfig {
        var scale: Double = 1
        var sleepAfterSeconds: Double = 0
        var muted = false
        var x: Double?
        var y: Double?
    }

    /// 从原 Cat Pet 的 config.json 继承一次位置/缩放，方便无痛替换。
    private static func importCatPetConfigIfNeeded(defaults: UserDefaults) -> ImportedConfig {
        var imported = ImportedConfig()
        guard defaults.object(forKey: Keys.scale) == nil,
              let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
              ).first else {
            return imported
        }
        let url = base
            .appendingPathComponent("cat-pet-codex", isDirectory: true)
            .appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let config = object as? [String: Any] else {
            return imported
        }
        if let value = config["scale"] as? Double {
            imported.scale = value
        }
        if let value = config["sleepAfterSeconds"] as? Double {
            imported.sleepAfterSeconds = value
        }
        if let value = config["muted"] as? Bool {
            imported.muted = value
        }
        return imported
    }
}
