import Darwin
import Foundation
import SystemConfiguration

final class NetworkSampler {
    private var lastCounters: (received: UInt64, sent: UInt64, time: TimeInterval)?
    private var cachedPrimaryInterface: (name: String, at: Date)?
    private var cachedInterfaceNames: [String: String] = [:]
    private var cachedLocalIP: (interface: String, ip: String)?
    private var lastIPLookup = Date.distantPast

    func sample() -> NetworkStatus {
        var status = NetworkStatus()

        let interfaceName = primaryInterfaceName() ?? "en0"
        status.interfaceName = interfaceName
        status.displayName = displayName(for: interfaceName)

        let now = ProcessInfo.processInfo.systemUptime
        let counters = interfaceCounters()[interfaceName]

        if let counters {
            if let previous = lastCounters, now > previous.time {
                let elapsed = now - previous.time
                status.downloadPerSecond = counters.received >= previous.received
                    ? Double(counters.received - previous.received) / elapsed : 0
                status.uploadPerSecond = counters.sent >= previous.sent
                    ? Double(counters.sent - previous.sent) / elapsed : 0
            }
            lastCounters = (counters.received, counters.sent, now)
        } else {
            lastCounters = nil
        }

        status.localIP = localIP(for: interfaceName)
        return status
    }

    // MARK: - 主网卡

    private func primaryInterfaceName() -> String? {
        if let cachedPrimaryInterface, Date().timeIntervalSince(cachedPrimaryInterface.at) < 30 {
            return cachedPrimaryInterface.name
        }
        if let name = storePrimaryInterface() ?? ipv4InterfaceName() {
            cachedPrimaryInterface = (name, Date())
            return name
        }
        return nil
    }

    private func storePrimaryInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "RunCat.PrimaryInterface" as CFString, nil, nil) else {
            return nil
        }
        guard let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString),
              let dictionary = value as? [String: Any],
              let name = dictionary["PrimaryInterface"] as? String else {
            return nil
        }
        return name
    }

    /// SCDynamicStore 不可用时（沙盒 / 权限），退化为选择有 IPv4 地址的物理网卡。
    private func ipv4InterfaceName() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }

        let excludedPrefixes = ["lo", "utun", "awdl", "llw", "anpi", "ap", "bridge", "gif", "stf", "p2p", "ipsec", "vmenet"]
        var candidates: [String] = []

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let entry = current.pointee
            if entry.ifa_addr?.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: entry.ifa_name)
                let isUp = (entry.ifa_flags & UInt32(IFF_UP)) != 0
                let isRunning = (entry.ifa_flags & UInt32(IFF_RUNNING)) != 0
                let isVirtual = excludedPrefixes.contains { name.hasPrefix($0) }
                if isUp && isRunning && !isVirtual && !candidates.contains(name) {
                    candidates.append(name)
                }
            }
            cursor = entry.ifa_next
        }

        return candidates.sorted { lhs, rhs in
            func score(_ name: String) -> Int {
                if name == "en0" { return 0 }
                if name.hasPrefix("en") { return 1 }
                return 2
            }
            return score(lhs) < score(rhs)
        }.first
    }

    // MARK: - 字节计数

    /// 通过 NET_RT_IFLIST2 读取 64 位收发字节数，避免 getifaddrs 32 位计数器溢出。
    private func interfaceCounters() -> [String: (received: UInt64, sent: UInt64)] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return [:] }

        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return [:] }

        var result: [String: (received: UInt64, sent: UInt64)] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr2>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   let dataOffset = MemoryLayout<if_msghdr2>.offset(of: \.ifm_data) {
                    let data = raw.loadUnaligned(
                        fromByteOffset: offset + dataOffset,
                        as: if_data64.self
                    )
                    var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ) + 1)
                    if if_indextoname(UInt32(header.ifm_index), &nameBuffer) != nil {
                        let name = String(cString: nameBuffer)
                        result[name] = (data.ifi_ibytes, data.ifi_obytes)
                    }
                }
                guard header.ifm_msglen > 0 else { break }
                offset += Int(header.ifm_msglen)
            }
        }
        return result
    }

    // MARK: - 名称与 IP

    private func displayName(for interfaceName: String) -> String {
        if let cached = cachedInterfaceNames[interfaceName] { return cached }

        var resolved: String?
        if let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for interface in interfaces {
                guard (SCNetworkInterfaceGetBSDName(interface) as String?) == interfaceName else { continue }
                if let type = SCNetworkInterfaceGetInterfaceType(interface) {
                    if CFEqual(type, kSCNetworkInterfaceTypeIEEE80211) {
                        resolved = "Wi-Fi"
                    } else if CFEqual(type, kSCNetworkInterfaceTypeEthernet) {
                        resolved = "以太网"
                    }
                }
                if resolved == nil,
                   let localized = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? {
                    resolved = localized
                }
                break
            }
        }

        let name = resolved ?? (interfaceName == "en0" ? "Wi-Fi" : interfaceName)
        cachedInterfaceNames[interfaceName] = name
        return name
    }

    private func localIP(for interfaceName: String) -> String {
        if let cached = cachedLocalIP, cached.interface == interfaceName,
           Date().timeIntervalSince(lastIPLookup) < 30 {
            return cached.ip
        }

        var address: String?
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return "" }
        defer { freeifaddrs(pointer) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let entry = current.pointee
            if entry.ifa_addr?.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: entry.ifa_name)
                if name == interfaceName {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(
                        entry.ifa_addr,
                        socklen_t(entry.ifa_addr.pointee.sa_len),
                        &host,
                        socklen_t(host.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    ) == 0 {
                        address = String(cString: host)
                        break
                    }
                }
            }
            cursor = entry.ifa_next
        }

        let ip = address ?? ""
        cachedLocalIP = (interfaceName, ip)
        lastIPLookup = Date()
        return ip
    }
}
