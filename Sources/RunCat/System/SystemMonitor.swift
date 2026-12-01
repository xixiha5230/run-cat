import Combine
import Foundation

@MainActor
final class SystemMonitor: ObservableObject {
    @Published private(set) var snapshot = SystemSnapshot()

    private let cpuSampler = CPUSampler()
    private let networkSampler = NetworkSampler()
    private var timer: Timer?
    private var tickCount = 0
    private var history: [Double]
    private var cachedStorage = StorageUsage()
    private var cachedBattery = BatteryStatus()

    init() {
        history = CPUHistoryStore.load()
        snapshot.cpuHistory = history
    }

    var currentCPU: Double { snapshot.cpu.total }

    func start(interval: TimeInterval) {
        stop()
        _ = cpuSampler.sample() // 预热，让第一次采样就能得到差值
        sampleNow()

        let timer = Timer(timeInterval: max(interval, 0.5), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func sampleNow() {
        tickCount += 1
        var next = snapshot

        if let usage = cpuSampler.sample() {
            next.cpu = usage
            history.append(usage.total)
            if history.count > CPUHistoryStore.capacity {
                history.removeFirst(history.count - CPUHistoryStore.capacity)
            }
            if tickCount % 5 == 0 {
                CPUHistoryStore.save(history)
            }
        }
        next.cpuHistory = history
        next.memory = MemoryReader.read()

        if tickCount % 5 == 1 {
            cachedStorage = StorageReader.read()
            cachedBattery = BatteryReader.read()
        }
        next.storage = cachedStorage
        next.battery = cachedBattery
        next.network = networkSampler.sample()
        next.uptime = ProcessInfo.processInfo.systemUptime
        next.timestamp = Date()
        snapshot = next
    }

    func persistHistory() {
        CPUHistoryStore.save(history)
    }
}
