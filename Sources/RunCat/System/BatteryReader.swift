import Foundation
import IOKit
import IOKit.ps

enum BatteryReader {
    static func read() -> BatteryStatus {
        var status = BatteryStatus()

        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let description = IOPSGetPowerSourceDescription(blob, source)?
                    .takeUnretainedValue() as? [String: Any] else { continue }
                guard (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }

                status.isPresent = true
                let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
                let maxCapacity = description[kIOPSMaxCapacityKey] as? Int ?? 100
                if maxCapacity > 0 {
                    status.percentage = Double(current) / Double(maxCapacity) * 100
                }
                status.isCharging = description[kIOPSIsChargingKey] as? Bool ?? false
                let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                status.powerSource = onAC ? "电源适配器" : "电池"
                break
            }
        }

        guard status.isPresent else { return status }

        if let details = smartBatteryDetails() {
            if let design = details.designCapacity, design > 0,
               let nominal = details.nominalCapacity ?? details.rawMaxCapacity {
                status.health = min(Double(nominal) / Double(design) * 100, 100)
            }
            status.cycleCount = details.cycleCount
            status.temperatureC = details.temperature
        }
        return status
    }

    private struct SmartBatteryDetails {
        var designCapacity: Int?
        var nominalCapacity: Int?
        var rawMaxCapacity: Int?
        var cycleCount: Int?
        var temperature: Double?
    }

    private static func smartBatteryDetails() -> SmartBatteryDetails? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var details = SmartBatteryDetails()
        details.designCapacity = intProperty(service, "DesignCapacity")
        details.nominalCapacity = intProperty(service, "NominalChargeCapacity")
        details.rawMaxCapacity = intProperty(service, "AppleRawMaxCapacity")
        details.cycleCount = intProperty(service, "CycleCount")

        if let raw = intProperty(service, "Temperature"), raw > 0 {
            // 不同机型单位不同：多数为 1/100 °C，部分为 1/10 °C
            if raw > 2000 {
                details.temperature = Double(raw) / 100
            } else if raw > 200 {
                details.temperature = Double(raw) / 10
            }
        }
        return details
    }

    private static func intProperty(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else { return nil }
        return (value as? NSNumber)?.intValue
    }
}
