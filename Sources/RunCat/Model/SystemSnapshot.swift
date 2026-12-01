import Foundation

struct CPUUsage: Equatable {
    var user: Double = 0
    var system: Double = 0
    var idle: Double = 100

    var total: Double {
        min(max(user + system, 0), 100)
    }
}

struct MemoryUsage: Equatable {
    var total: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var swapUsed: UInt64 = 0

    var used: UInt64 { app &+ wired &+ compressed }

    var usedFraction: Double {
        guard total > 0 else { return 0 }
        return min(Double(used) / Double(total), 1)
    }

    /// RunCat 的「压力」= (联动内存 + 被压缩内存) / 物理内存
    var pressureFraction: Double {
        guard total > 0 else { return 0 }
        return min(Double(wired &+ compressed) / Double(total), 1)
    }
}

struct StorageUsage: Equatable {
    var total: UInt64 = 0
    var free: UInt64 = 0

    var used: UInt64 { total > free ? total - free : 0 }

    var usedFraction: Double {
        guard total > 0 else { return 0 }
        return min(Double(used) / Double(total), 1)
    }
}

struct BatteryStatus: Equatable {
    var isPresent = false
    var percentage: Double = 0
    var health: Double?
    var cycleCount: Int?
    var temperatureC: Double?
    var isCharging = false
    var powerSource = ""

    var iconName: String {
        guard isPresent else { return "battery.0" }
        switch percentage {
        case 87.5...: return "battery.100"
        case 62.5..<87.5: return "battery.75"
        case 37.5..<62.5: return "battery.50"
        case 12.5..<37.5: return "battery.25"
        default: return "battery.0"
        }
    }
}

struct NetworkStatus: Equatable {
    var interfaceName = ""
    var displayName = ""
    var localIP = ""
    var uploadPerSecond: Double = 0
    var downloadPerSecond: Double = 0
}

struct SystemSnapshot: Equatable {
    var cpu = CPUUsage()
    var cpuHistory: [Double] = []
    var memory = MemoryUsage()
    var storage = StorageUsage()
    var battery = BatteryStatus()
    var network = NetworkStatus()
    var uptime: TimeInterval = 0
    var timestamp = Date()
}

extension SystemSnapshot {
    /// 用于界面预览 / 截图校验的示例数据
    static var preview: SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.cpu = CPUUsage(user: 37.7, system: 23.4, idle: 38.9)
        snapshot.cpuHistory = [
            18, 22, 20, 26, 31, 28, 34, 30, 36, 41, 38, 44, 40, 46, 52, 48,
            44, 50, 55, 51, 58, 54, 61, 57, 62, 59, 64, 60, 58, 63, 67, 62,
            58, 55, 61, 66, 62, 58, 63, 68, 64, 60, 65, 70, 66, 61, 57, 62,
            66, 61, 57, 53, 58, 63, 59, 55, 60, 64, 60, 56, 61, 65, 61, 57
        ]
        snapshot.memory = MemoryUsage(
            total: 17_179_869_184,
            app: 3_500_000_000,
            wired: 4_000_000_000,
            compressed: 6_700_000_000,
            swapUsed: 512_000_000
        )
        snapshot.storage = StorageUsage(total: 494_384_795_648, free: 129_000_000_000)
        snapshot.battery = BatteryStatus(
            isPresent: true,
            percentage: 99.1,
            health: 87.8,
            cycleCount: 94,
            temperatureC: 30.6,
            isCharging: false,
            powerSource: "电池"
        )
        snapshot.network = NetworkStatus(
            interfaceName: "en0",
            displayName: "Wi-Fi",
            localIP: "10.18.192.1",
            uploadPerSecond: 285_100,
            downloadPerSecond: 98_700
        )
        snapshot.uptime = 86_400 * 3 + 3600 * 5
        return snapshot
    }
}
