import Foundation

enum PetHookCLI {
    static func runFromCommandLine() -> Int32? {
        let arguments = CommandLine.arguments

        if arguments.contains("--hook-status") {
            let statuses = PetHookInstaller.detectedStatuses()
            if statuses.isEmpty {
                print("没有检测到 Agent 配置目录")
                return 0
            }
            for status in statuses {
                let mark = status.installed ? "✓" : "·"
                print("\(mark) \(status.integration.displayName)")
            }
            return 0
        }

        if arguments.contains("--install-hooks") {
            let results = PetHookInstaller.installDetected()
            for result in results {
                if let error = result.error {
                    print("✗ \(result.agent.displayName): \(error)")
                } else if result.changed {
                    print("✓ \(result.agent.displayName) 已安装")
                } else {
                    print("· \(result.agent.displayName) 无变化")
                }
            }
            return results.allSatisfy(\.succeeded) ? 0 : 1
        }

        if arguments.contains("--uninstall-hooks") {
            var failed = false
            for integration in PetHookInstaller.detectedIntegrations() {
                do {
                    let result = try PetHookInstaller.uninstall(integration)
                    print(
                        result.changed
                            ? "✓ \(integration.displayName) 已移除"
                            : "· \(integration.displayName) 无变化"
                    )
                } catch {
                    failed = true
                    print("✗ \(integration.displayName): \(error.localizedDescription)")
                }
            }
            return failed ? 1 : 0
        }

        return nil
    }
}
