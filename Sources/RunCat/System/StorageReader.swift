import Foundation

enum StorageReader {
    static func read() -> StorageUsage {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            return StorageUsage()
        }

        let total = UInt64(max(values.volumeTotalCapacity ?? 0, 0))
        // 优先使用「重要用途可用容量」，它会把可清理的 APFS 空间算进来，和 Finder 一致。
        let importantFree = values.volumeAvailableCapacityForImportantUsage ?? 0
        let plainFree = Int64(values.volumeAvailableCapacity ?? 0)
        let free = UInt64(max(max(importantFree, plainFree), 0))
        return StorageUsage(total: total, free: min(free, total))
    }
}
