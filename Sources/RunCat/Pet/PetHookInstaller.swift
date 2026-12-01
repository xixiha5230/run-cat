import Foundation

enum PetHookInstaller {
    enum InstallError: LocalizedError {
        case invalidConfig
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidConfig:
                return "~/.codex/hooks.json 格式无法识别"
            case .writeFailed(let message):
                return message
            }
        }
    }

    private static let events = [
        "SessionStart",
        "UserPromptSubmit",
        "PreToolUse",
        "PostToolUse",
        "PermissionRequest",
        "Stop",
        "Interrupt",
        "SessionEnd"
    ]

    static var codexHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("hooks.json")
    }

    static var isCodexInstalled: Bool {
        guard let data = try? Data(contentsOf: codexHooksURL),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return events.contains { event in
            let groups = hooks[event] as? [Any] ?? []
            return groups.contains(where: containsOurCommand)
        }
    }

    /// 合并写入 Codex hooks；保留 Orca、git-ai 等其他 hook。
    @discardableResult
    static func installCodexHooks() throws -> Bool {
        let url = codexHooksURL
        var root: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let dict = object as? [String: Any] else {
                throw InstallError.invalidConfig
            }
            root = dict
        }

        var hooks = root["hooks"] as? [String: Any] ?? [:]
        var changed = false
        for event in events {
            var groups = hooks[event] as? [Any] ?? []
            if groups.contains(where: containsOurCommand) {
                continue
            }
            groups.append([
                "hooks": [
                    [
                        "type": "command",
                        "command": command,
                        "timeout": 3,
                        "statusMessage": "同步状态到 RunCat"
                    ]
                ]
            ])
            hooks[event] = groups
            changed = true
        }
        guard changed else { return false }

        root["hooks"] = hooks
        let data: Data
        do {
            data = try JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys]
            )
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }

        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let backup = url.appendingPathExtension("bak.\(Int(Date().timeIntervalSince1970))")
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.copyItem(at: url, to: backup)
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }
        return true
    }

    private static var command: String {
        let uid = getuid()
        return """
        umask 077; d='/tmp/cat-pet-codex-\(uid)/hook-queue/codex'; mkdir -p "$d"; b="$d/$(date +%s)-$$"; { printf 'TERM_PROGRAM=%s\\n' "${TERM_PROGRAM-}"; printf 'WARP_FOCUS_URL=%s\\n' "${WARP_FOCUS_URL-}"; printf 'TTY=%s\\n' "$(ps -o tty= -p $$ 2>/dev/null || true)"; } > "$b.env"; cat > "$b.json.tmp"; mv "$b.json.tmp" "$b.json"
        """
    }

    private static func containsOurCommand(_ value: Any) -> Bool {
        guard let group = value as? [String: Any] else { return false }
        if let hooks = group["hooks"] as? [Any] {
            return hooks.contains(where: containsOurCommand)
        }
        if let command = group["command"] as? String {
            return command.contains("hook-queue/codex") && command.contains("cat-pet-codex")
        }
        return false
    }
}
