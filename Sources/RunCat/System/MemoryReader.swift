import Darwin

enum MemoryReader {
    static let physicalMemory: UInt64 = {
        var size: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &length, nil, 0)
        return size
    }()

    static var pageSize: UInt64 {
        UInt64(vm_kernel_page_size)
    }

    static func read(total: UInt64 = physicalMemory) -> MemoryUsage {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return MemoryUsage(total: total)
        }

        let page = pageSize
        let internalPages = UInt64(stats.internal_page_count)
        let purgeablePages = min(UInt64(stats.purgeable_count), internalPages)

        return MemoryUsage(
            total: total,
            app: (internalPages - purgeablePages) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            swapUsed: swapUsage()
        )
    }

    private static func swapUsage() -> UInt64 {
        var usage = xsw_usage()
        var length = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &length, nil, 0) == 0 else { return 0 }
        return usage.xsu_used
    }
}
