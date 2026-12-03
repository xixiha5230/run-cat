import AppKit
import Foundation

/// 隐藏的运行状态心跳：RUNCAT_DIAGNOSTICS=/tmp/runcat.log ./RunCat.app/...
/// 用于在没有截图 / 进程查询权限的环境里确认 App 真正跑起来了。
@MainActor
enum Diagnostics {
    static func installIfRequested(
        monitor: SystemMonitor,
        controller: StatusItemController
    ) {
        if let snapshotPath = ProcessInfo.processInfo.environment["RUNCAT_SNAPSHOT_POPOVER"],
           !snapshotPath.isEmpty {
            let delay = ProcessInfo.processInfo.environment["RUNCAT_SNAPSHOT_DELAY"].flatMap(TimeInterval.init) ?? 2.5
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated {
                    controller.capturePopover(to: snapshotPath)
                }
            }
        }

        if let windowPath = ProcessInfo.processInfo.environment["RUNCAT_SNAPSHOT_WINDOW"],
           !windowPath.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                MainActor.assumeIsolated {
                    let candidates = NSApp.windows.filter { $0.isVisible && $0.frame.width > 100 }
                    guard let window = candidates.max(by: {
                        $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
                    }) else { return }
                    WindowSnapshot.save(window: window, to: windowPath)
                }
            }
        }

        if let petPath = ProcessInfo.processInfo.environment["RUNCAT_SNAPSHOT_PET"],
           !petPath.isEmpty {
            let delay = ProcessInfo.processInfo.environment["RUNCAT_PET_SNAPSHOT_DELAY"]
                .flatMap(TimeInterval.init) ?? 3
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated {
                    controller.capturePet(to: petPath)
                }
            }
        }

        guard let path = ProcessInfo.processInfo.environment["RUNCAT_DIAGNOSTICS"], !path.isEmpty else {
            return
        }

        FileManager.default.createFile(atPath: path, contents: nil)
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let snapshot = monitor.snapshot
                let line = String(
                    format: "%@ cpu=%.1f hist=%d mem=%.1f%% storage=%.1f%% net=%@(%@) %@\n",
                    Date().formatted(date: .omitted, time: .standard),
                    snapshot.cpu.total,
                    snapshot.cpuHistory.count,
                    snapshot.memory.usedFraction * 100,
                    snapshot.storage.usedFraction * 100,
                    snapshot.network.displayName,
                    snapshot.network.localIP,
                    controller.diagnosticSummary
                )
                guard let handle = FileHandle(forWritingAtPath: path) else { return }
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}
