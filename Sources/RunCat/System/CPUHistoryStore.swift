import Foundation

/// CPU 曲线缓存：跨面板开关、跨 App 重启保留历史采样。
enum CPUHistoryStore {
    static let capacity = 120
    private static let key = "cpuHistoryCache"

    static func load() -> [Double] {
        let stored = UserDefaults.standard.array(forKey: key) as? [NSNumber]
        return (stored ?? []).map(\.doubleValue).suffix(capacity).map { $0 }
    }

    static func save(_ values: [Double]) {
        UserDefaults.standard.set(values.suffix(capacity).map { $0 }, forKey: key)
    }
}
