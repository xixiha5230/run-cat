import Darwin

/// 通过 host_processor_info 读取每个核心的 tick，两次采样求差得到瞬时 CPU 占用。
final class CPUSampler {
    private var previousTicks: [UInt64] = []

    func sample() -> CPUUsage? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &info,
            &infoCount
        )
        guard result == KERN_SUCCESS, let info, cpuCount > 0 else { return nil }

        defer {
            let address = vm_address_t(truncatingIfNeeded: UInt(bitPattern: info))
            let size = vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, address, size)
        }

        let stateCount = Int(CPU_STATE_MAX)
        var ticks = [UInt64](repeating: 0, count: Int(cpuCount) * stateCount)
        for cpu in 0..<Int(cpuCount) {
            for state in 0..<stateCount {
                let value = info[cpu * stateCount + state]
                ticks[cpu * stateCount + state] = value > 0 ? UInt64(value) : 0
            }
        }

        defer { previousTicks = ticks }
        guard previousTicks.count == ticks.count else { return nil }

        var deltaUser = 0.0
        var deltaSystem = 0.0
        var deltaIdle = 0.0
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * stateCount
            deltaUser += delta(ticks[base + Int(CPU_STATE_USER)], previousTicks[base + Int(CPU_STATE_USER)])
            deltaUser += delta(ticks[base + Int(CPU_STATE_NICE)], previousTicks[base + Int(CPU_STATE_NICE)])
            deltaSystem += delta(ticks[base + Int(CPU_STATE_SYSTEM)], previousTicks[base + Int(CPU_STATE_SYSTEM)])
            deltaIdle += delta(ticks[base + Int(CPU_STATE_IDLE)], previousTicks[base + Int(CPU_STATE_IDLE)])
        }

        let total = deltaUser + deltaSystem + deltaIdle
        guard total > 0 else { return nil }

        return CPUUsage(
            user: deltaUser / total * 100,
            system: deltaSystem / total * 100,
            idle: deltaIdle / total * 100
        )
    }

    private func delta(_ current: UInt64, _ previous: UInt64) -> Double {
        guard current >= previous else { return 0 }
        return Double(current - previous)
    }
}
