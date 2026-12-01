import Combine
import Foundation

@MainActor
final class PetPreferences: ObservableObject {
    enum Renderer: String, CaseIterable, Identifiable {
        case web
        case native

        var id: String { rawValue }
        var title: String {
            switch self {
            case .web: return "完全复刻（WebKit）"
            case .native: return "原生轻量"
            }
        }
    }

    private enum Keys {
        static let enabled = "petEnabled"
        static let scale = "petScale"
        static let sleepAfter = "petSleepAfterSeconds"
        static let muted = "petMuted"
        static let x = "petX"
        static let y = "petY"
        static let renderer = "petRenderer"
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

    @Published var renderer: Renderer {
        didSet { defaults.set(renderer.rawValue, forKey: Keys.renderer) }
    }

    @Published var x: Double?
    @Published var y: Double?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let imported = Self.importCatPetConfigIfNeeded(defaults: defaults)
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        scale = Self.clampScale(defaults.object(forKey: Keys.scale) as? Double ?? imported.scale)
        sleepAfterSeconds = max(
            0,
            defaults.object(forKey: Keys.sleepAfter) as? Double ?? imported.sleepAfterSeconds
        )
        muted = defaults.object(forKey: Keys.muted) as? Bool ?? imported.muted
        renderer = Renderer(
            rawValue: defaults.string(forKey: Keys.renderer) ?? ""
        ) ?? .web
        x = defaults.object(forKey: Keys.x) as? Double ?? imported.x
        y = defaults.object(forKey: Keys.y) as? Double ?? imported.y

        if defaults.object(forKey: Keys.scale) == nil {
            defaults.set(scale, forKey: Keys.scale)
        }
        if defaults.object(forKey: Keys.sleepAfter) == nil {
            defaults.set(sleepAfterSeconds, forKey: Keys.sleepAfter)
        }
        if defaults.object(forKey: Keys.muted) == nil {
            defaults.set(muted, forKey: Keys.muted)
        }
        defaults.set(renderer.rawValue, forKey: Keys.renderer)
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
