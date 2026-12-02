import Foundation

enum PetHookStyle {
    case nested
    case cursorFlat
    case windsurfFlat
    case antigravityNested
    case kiroFlat
    case openCodePlugin
    case piExtension
}

struct PetHookIntegration: Identifiable, Equatable {
    let agent: PetAgent
    let displayName: String
    let style: PetHookStyle
    let events: [String]
    let relativePath: [String]
    let relativeRoot: [String]
    let supportsWaiting: Bool
    let note: String?

    var id: String { agent.rawValue }

    func fileURL(homeDirectory: URL) -> URL {
        relativePath.reduce(homeDirectory) { $0.appendingPathComponent($1) }
    }

    func rootURL(homeDirectory: URL) -> URL {
        relativeRoot.reduce(homeDirectory) { $0.appendingPathComponent($1) }
    }
}

struct PetHookAgentStatus: Identifiable {
    let integration: PetHookIntegration
    let installed: Bool

    var id: String { integration.id }
}

struct PetHookInstallResult {
    let agent: PetAgent
    let file: URL
    let changed: Bool
    let backup: URL?
    let error: String?

    var succeeded: Bool { error == nil }
}

enum PetHookInstaller {
    enum InstallError: LocalizedError {
        case invalidConfig(URL)
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidConfig(let url):
                return "\(url.path) 不是可识别的 JSON 对象"
            case .writeFailed(let message):
                return message
            }
        }
    }

    private static let commandMarker = "X-Cat-Pet: 1"
    private static let pluginMarker = "RunCat integration (auto-generated) X-Cat-Pet: 1"

    static let integrations: [PetHookIntegration] = [
        PetHookIntegration(
            agent: .claude,
            displayName: "Claude Code",
            style: .nested,
            events: [
                "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                "Notification", "Stop", "SessionEnd"
            ],
            relativePath: [".claude", "settings.json"],
            relativeRoot: [".claude"],
            supportsWaiting: true,
            note: nil
        ),
        PetHookIntegration(
            agent: .codex,
            displayName: "Codex",
            style: .nested,
            events: [
                "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                "PermissionRequest", "Stop", "Interrupt", "SessionEnd"
            ],
            relativePath: [".codex", "hooks.json"],
            relativeRoot: [".codex"],
            supportsWaiting: true,
            note: "会确保 config.toml 的 [features] hooks = true"
        ),
        PetHookIntegration(
            agent: .gemini,
            displayName: "Gemini CLI",
            style: .nested,
            events: [
                "SessionStart", "BeforeAgent", "BeforeTool", "AfterTool",
                "Notification", "AfterAgent", "SessionEnd"
            ],
            relativePath: [".gemini", "settings.json"],
            relativeRoot: [".gemini"],
            supportsWaiting: true,
            note: nil
        ),
        PetHookIntegration(
            agent: .cursor,
            displayName: "Cursor",
            style: .cursorFlat,
            events: [
                "sessionStart", "sessionEnd", "beforeSubmitPrompt", "afterAgentResponse",
                "postToolUse", "postToolUseFailure", "afterShellExecution",
                "afterMCPExecution", "afterFileEdit", "afterTabFileEdit", "stop"
            ],
            relativePath: [".cursor", "hooks.json"],
            relativeRoot: [".cursor"],
            supportsWaiting: false,
            note: "只同步运行状态；Cursor 的等待确认需要额外读取数据库"
        ),
        PetHookIntegration(
            agent: .opencode,
            displayName: "opencode",
            style: .openCodePlugin,
            events: [],
            relativePath: [".config", "opencode", "plugin", "cat-pet.js"],
            relativeRoot: [".config", "opencode"],
            supportsWaiting: false,
            note: nil
        ),
        PetHookIntegration(
            agent: .windsurf,
            displayName: "Windsurf",
            style: .windsurfFlat,
            events: ["pre_user_prompt", "post_cascade_response"],
            relativePath: [".codeium", "windsurf", "hooks.json"],
            relativeRoot: [".codeium", "windsurf"],
            supportsWaiting: false,
            note: nil
        ),
        PetHookIntegration(
            agent: .antigravity,
            displayName: "Antigravity",
            style: .antigravityNested,
            events: ["PreInvocation", "PreToolUse", "PostToolUse", "Stop"],
            relativePath: [".gemini", "config", "hooks.json"],
            relativeRoot: [".gemini", "config"],
            supportsWaiting: false,
            note: nil
        ),
        PetHookIntegration(
            agent: .copilot,
            displayName: "GitHub Copilot CLI",
            style: .cursorFlat,
            events: ["SessionStart", "UserPromptSubmit", "PostToolUse", "Stop"],
            relativePath: [".copilot", "hooks", "cat-pet.json"],
            relativeRoot: [".copilot"],
            supportsWaiting: false,
            note: nil
        ),
        PetHookIntegration(
            agent: .kiro,
            displayName: "Kiro CLI",
            style: .kiroFlat,
            events: ["agentSpawn", "userPromptSubmit", "postToolUse", "stop"],
            relativePath: [".kiro", "agents", "default.json"],
            relativeRoot: [".kiro"],
            supportsWaiting: false,
            note: nil
        ),
        PetHookIntegration(
            agent: .droid,
            displayName: "Factory Droid",
            style: .nested,
            events: [
                "SessionStart", "UserPromptSubmit", "PreToolUse",
                "Notification", "Stop", "SessionEnd"
            ],
            relativePath: [".factory", "hooks.json"],
            relativeRoot: [".factory"],
            supportsWaiting: true,
            note: nil
        ),
        PetHookIntegration(
            agent: .grok,
            displayName: "Grok Build",
            style: .nested,
            events: [
                "SessionStart", "UserPromptSubmit", "PostToolUse",
                "Notification", "Stop", "SessionEnd"
            ],
            relativePath: [".grok", "hooks", "cat-pet.json"],
            relativeRoot: [".grok"],
            supportsWaiting: true,
            note: nil
        ),
        PetHookIntegration(
            agent: .pi,
            displayName: "Pi",
            style: .piExtension,
            events: [],
            relativePath: [".pi", "agent", "extensions", "cat-pet.ts"],
            relativeRoot: [".pi"],
            supportsWaiting: false,
            note: nil
        )
    ]

    static var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    static func integration(for agent: PetAgent) -> PetHookIntegration? {
        integrations.first { $0.agent == agent }
    }

    /// 只显示本机已经存在的 Agent 配置目录，或已经装过 hook 的 Agent。
    static func detectedIntegrations(homeDirectory: URL = homeDirectory) -> [PetHookIntegration] {
        let fileManager = FileManager.default
        return integrations.filter { integration in
            fileManager.fileExists(
                atPath: integration.rootURL(homeDirectory: homeDirectory).path
            ) || isInstalled(integration, homeDirectory: homeDirectory)
        }
    }

    static func detectedStatuses(
        homeDirectory: URL = homeDirectory
    ) -> [PetHookAgentStatus] {
        detectedIntegrations(homeDirectory: homeDirectory).map { integration in
            PetHookAgentStatus(
                integration: integration,
                installed: isInstalled(integration, homeDirectory: homeDirectory)
            )
        }
    }

    static func statuses(homeDirectory: URL = homeDirectory) -> [PetHookAgentStatus] {
        integrations.map { integration in
            PetHookAgentStatus(
                integration: integration,
                installed: isInstalled(integration, homeDirectory: homeDirectory)
            )
        }
    }

    static func isInstalled(
        _ integration: PetHookIntegration,
        homeDirectory: URL = homeDirectory
    ) -> Bool {
        let file = integration.fileURL(homeDirectory: homeDirectory)
        guard FileManager.default.fileExists(atPath: file.path) else { return false }

        if integration.style == .openCodePlugin || integration.style == .piExtension {
            guard let content = try? String(contentsOf: file, encoding: .utf8) else {
                return false
            }
            return content.contains(pluginMarker)
        }

        guard let root = try? readJSONObject(at: file) else { return false }
        switch integration.style {
        case .nested:
            return isInstalledNested(root: root, integration: integration)
        case .cursorFlat, .windsurfFlat, .kiroFlat:
            return isInstalledFlat(root: root, integration: integration)
        case .antigravityNested:
            return isInstalledAntigravity(root: root, integration: integration)
        case .openCodePlugin, .piExtension:
            return false
        }
    }

    @discardableResult
    static func install(
        _ integration: PetHookIntegration,
        homeDirectory: URL = homeDirectory
    ) throws -> PetHookInstallResult {
        let file = integration.fileURL(homeDirectory: homeDirectory)
        let result: (changed: Bool, backup: URL?)

        switch integration.style {
        case .openCodePlugin:
            result = try installPlugin(
                file: file,
                content: openCodePlugin()
            )
        case .piExtension:
            result = try installPlugin(
                file: file,
                content: piExtension()
            )
        case .nested, .cursorFlat, .windsurfFlat, .antigravityNested, .kiroFlat:
            var root = try readJSONObjectIfPresent(at: file)
            let before = try jsonData(root)

            switch integration.style {
            case .nested:
                installNested(root: &root, integration: integration)
            case .cursorFlat, .windsurfFlat, .kiroFlat:
                installFlat(root: &root, integration: integration)
            case .antigravityNested:
                installAntigravity(root: &root, integration: integration)
            case .openCodePlugin, .piExtension:
                break
            }

            if integration.agent == .kiro, root["name"] == nil {
                root["name"] = file.deletingPathExtension().lastPathComponent
            }

            let after = try jsonData(root)
            if before == after {
                result = (false, nil)
            } else {
                let backup = try backupIfPresent(file)
                try write(after, to: file)
                result = (true, backup)
            }
        }

        if integration.agent == .codex {
            try ensureCodexHooksEnabled(homeDirectory: homeDirectory)
        }

        return PetHookInstallResult(
            agent: integration.agent,
            file: file,
            changed: result.changed,
            backup: result.backup,
            error: nil
        )
    }

    @discardableResult
    static func uninstall(
        _ integration: PetHookIntegration,
        homeDirectory: URL = homeDirectory
    ) throws -> PetHookInstallResult {
        let file = integration.fileURL(homeDirectory: homeDirectory)
        guard FileManager.default.fileExists(atPath: file.path) else {
            return PetHookInstallResult(
                agent: integration.agent,
                file: file,
                changed: false,
                backup: nil,
                error: nil
            )
        }

        if integration.style == .openCodePlugin || integration.style == .piExtension {
            let content = try String(contentsOf: file, encoding: .utf8)
            guard content.contains(pluginMarker) else {
                return PetHookInstallResult(
                    agent: integration.agent,
                    file: file,
                    changed: false,
                    backup: nil,
                    error: nil
                )
            }
            let backup = try backupIfPresent(file)
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                throw InstallError.writeFailed(error.localizedDescription)
            }
            return PetHookInstallResult(
                agent: integration.agent,
                file: file,
                changed: true,
                backup: backup,
                error: nil
            )
        }

        var root = try readJSONObject(at: file)
        let before = try jsonData(root)
        switch integration.style {
        case .nested:
            uninstallNested(root: &root, integration: integration)
        case .cursorFlat, .windsurfFlat, .kiroFlat:
            uninstallFlat(root: &root, integration: integration)
        case .antigravityNested:
            uninstallAntigravity(root: &root, integration: integration)
        case .openCodePlugin, .piExtension:
            break
        }

        let after = try jsonData(root)
        guard before != after else {
            return PetHookInstallResult(
                agent: integration.agent,
                file: file,
                changed: false,
                backup: nil,
                error: nil
            )
        }
        let backup = try backupIfPresent(file)
        try write(after, to: file)
        return PetHookInstallResult(
            agent: integration.agent,
            file: file,
            changed: true,
            backup: backup,
            error: nil
        )
    }

    static func installDetected(
        homeDirectory: URL = homeDirectory
    ) -> [PetHookInstallResult] {
        detectedIntegrations(homeDirectory: homeDirectory).map { integration in
            do {
                return try install(integration, homeDirectory: homeDirectory)
            } catch {
                return PetHookInstallResult(
                    agent: integration.agent,
                    file: integration.fileURL(homeDirectory: homeDirectory),
                    changed: false,
                    backup: nil,
                    error: error.localizedDescription
                )
            }
        }
    }

    // MARK: - Nested hooks (Claude / Codex / Gemini / Droid / Grok)

    private static func installNested(
        root: inout [String: Any],
        integration: PetHookIntegration
    ) {
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in integration.events {
            var groups = hooks[event] as? [Any] ?? []
            groups.removeAll { isOurNestedGroup($0, agent: integration.agent) }
            var handler: [String: Any] = [
                "type": "command",
                "command": command(for: integration, event: event),
                "timeout": 3
            ]
            if integration.agent == .codex {
                handler["statusMessage"] = "同步状态到 RunCat"
            }
            groups.append(["hooks": [handler]])
            hooks[event] = groups
        }
        root["hooks"] = hooks
    }

    private static func uninstallNested(
        root: inout [String: Any],
        integration: PetHookIntegration
    ) {
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in integration.events {
            var groups = hooks[event] as? [Any] ?? []
            groups.removeAll { isOurNestedGroup($0, agent: integration.agent) }
            if groups.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = groups
            }
        }
        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
    }

    private static func isInstalledNested(
        root: [String: Any],
        integration: PetHookIntegration
    ) -> Bool {
        guard let hooks = root["hooks"] as? [String: Any], !integration.events.isEmpty else {
            return false
        }
        return integration.events.allSatisfy { event in
            let groups = hooks[event] as? [Any] ?? []
            return groups.contains { isOurNestedGroup($0, agent: integration.agent) }
        }
    }

    // MARK: - Flat hooks (Cursor / Windsurf / Copilot / Kiro)

    private static func installFlat(
        root: inout [String: Any],
        integration: PetHookIntegration
    ) {
        if integration.style == .cursorFlat {
            root["version"] = 1
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in integration.events {
            var items = hooks[event] as? [Any] ?? []
            items.removeAll { isOurFlatItem($0, agent: integration.agent) }
            let command = command(for: integration, event: event)
            let entry: [String: Any]
            switch integration.style {
            case .cursorFlat:
                entry = ["command": command, "type": "command", "timeout": 3]
            case .windsurfFlat:
                entry = ["command": command, "show_output": false]
            case .kiroFlat:
                entry = ["command": command]
            default:
                entry = ["command": command]
            }
            items.append(entry)
            hooks[event] = items
        }
        root["hooks"] = hooks
    }

    private static func uninstallFlat(
        root: inout [String: Any],
        integration: PetHookIntegration
    ) {
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in integration.events {
            var items = hooks[event] as? [Any] ?? []
            items.removeAll { isOurFlatItem($0, agent: integration.agent) }
            if items.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = items
            }
        }
        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
    }

    private static func isInstalledFlat(
        root: [String: Any],
        integration: PetHookIntegration
    ) -> Bool {
        guard let hooks = root["hooks"] as? [String: Any], !integration.events.isEmpty else {
            return false
        }
        return integration.events.allSatisfy { event in
            let items = hooks[event] as? [Any] ?? []
            return items.contains { isOurFlatItem($0, agent: integration.agent) }
        }
    }

    // MARK: - Antigravity

    private static func installAntigravity(
        root: inout [String: Any],
        integration: PetHookIntegration
    ) {
        var group = root["cat-pet"] as? [String: Any] ?? [:]
        for event in integration.events {
            var entries = group[event] as? [Any] ?? []
            entries.removeAll {
                isOurAntigravityEntry($0, event: event, agent: integration.agent)
            }
            let handler: [String: Any] = [
                "type": "command",
                "command": command(for: integration, event: event),
                "timeout": 3
            ]
            if event == "PreToolUse" || event == "PostToolUse" {
                entries.append(["matcher": "*", "hooks": [handler]])
            } else {
                entries.append(handler)
            }
            group[event] = entries
        }
        root["cat-pet"] = group
    }

    private static func uninstallAntigravity(
        root: inout [String: Any],
        integration: PetHookIntegration
    ) {
        var group = root["cat-pet"] as? [String: Any] ?? [:]
        for event in integration.events {
            var entries = group[event] as? [Any] ?? []
            entries.removeAll {
                isOurAntigravityEntry($0, event: event, agent: integration.agent)
            }
            if entries.isEmpty {
                group.removeValue(forKey: event)
            } else {
                group[event] = entries
            }
        }
        if group.isEmpty {
            root.removeValue(forKey: "cat-pet")
        } else {
            root["cat-pet"] = group
        }
    }

    private static func isInstalledAntigravity(
        root: [String: Any],
        integration: PetHookIntegration
    ) -> Bool {
        guard let group = root["cat-pet"] as? [String: Any], !integration.events.isEmpty else {
            return false
        }
        return integration.events.allSatisfy { event in
            let entries = group[event] as? [Any] ?? []
            return entries.contains {
                isOurAntigravityEntry($0, event: event, agent: integration.agent)
            }
        }
    }

    // MARK: - Hook commands and matching

    private static func command(
        for integration: PetHookIntegration,
        event: String
    ) -> String {
        let directory = queueDirectory.appendingPathComponent(
            integration.agent.rawValue,
            isDirectory: true
        ).path
        let write = """
        umask 077; d=\(shellQuote(directory)); mkdir -p "$d"; b="$d/$(date +%s)-$$"; { printf 'TERM_PROGRAM=%s\\n' "${TERM_PROGRAM-}"; printf 'WARP_FOCUS_URL=%s\\n' "${WARP_FOCUS_URL-}"; printf 'TTY=%s\\n' "$(ps -o tty= -p $$ 2>/dev/null || true)"; } > "$b.env"; cat > "$b.json.tmp"; mv "$b.json.tmp" "$b.json"
        """

        if integration.style == .cursorFlat {
            let response = event == "beforeSubmitPrompt" ? #"{"continue":true}"# : "{}"
            return "\(write); printf '%s\\n' \(shellQuote(response)) # \(commandMarker)"
        }
        return "\(write) # \(commandMarker)"
    }

    private static var queueDirectory: URL {
        URL(fileURLWithPath: "/tmp/cat-pet-codex-\(getuid())", isDirectory: true)
            .appendingPathComponent("hook-queue", isDirectory: true)
    }

    private static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func isOurCommand(_ command: Any?, agent: PetAgent) -> Bool {
        guard let command = command as? String else { return false }
        guard command.contains("hook-queue/\(agent.rawValue)") else { return false }
        return command.contains(commandMarker)
            || command.contains("cat-pet-codex")
            || command.contains("RunCat")
    }

    private static func isOurNestedGroup(_ value: Any, agent: PetAgent) -> Bool {
        guard let group = value as? [String: Any] else { return false }
        if let hooks = group["hooks"] as? [Any] {
            return hooks.contains { isOurNestedGroup($0, agent: agent) }
        }
        return isOurCommand(group["command"], agent: agent)
    }

    private static func isOurFlatItem(_ value: Any, agent: PetAgent) -> Bool {
        guard let item = value as? [String: Any] else { return false }
        return isOurCommand(item["command"], agent: agent)
    }

    private static func isOurAntigravityEntry(
        _ value: Any,
        event: String,
        agent: PetAgent
    ) -> Bool {
        if event == "PreToolUse" || event == "PostToolUse" {
            return isOurNestedGroup(value, agent: agent)
        }
        return isOurFlatItem(value, agent: agent)
    }

    // MARK: - Plugin files (opencode / Pi)

    private static func installPlugin(
        file: URL,
        content: String
    ) throws -> (changed: Bool, backup: URL?) {
        if let existing = try? String(contentsOf: file, encoding: .utf8), existing == content {
            return (false, nil)
        }
        let backup = try backupIfPresent(file)
        try write(Data(content.utf8), to: file)
        return (true, backup)
    }

    private static func openCodePlugin() -> String {
        let queue = queueDirectory.appendingPathComponent(
            PetAgent.opencode.rawValue,
            isDirectory: true
        ).path
        return """
        // \(pluginMarker)
        // Reports opencode lifecycle to RunCat. Safe to delete to uninstall.
        import { mkdirSync, renameSync, writeFileSync } from "node:fs"
        import { join } from "node:path"

        const QUEUE = \(jsString(queue))

        function report(state, directory) {
          try {
            const cwd = directory || process.cwd()
            mkdirSync(QUEUE, { recursive: true })
            const base = join(
              QUEUE,
              `${Math.floor(Date.now() / 1000)}-${process.pid}-${Math.random().toString(36).slice(2)}`
            )
            const env = [
              `TERM_PROGRAM=${process.env.TERM_PROGRAM || ""}`,
              `WARP_FOCUS_URL=${process.env.WARP_FOCUS_URL || ""}`,
              "TTY="
            ].join("\\n") + "\\n"
            writeFileSync(`${base}.env`, env)
            const payload = {
              agent: "opencode",
              event: state,
              session_id: "opencode:" + (cwd || "default"),
              cwd,
              label: cwd ? cwd.split("/").pop() : "opencode"
            }
            writeFileSync(`${base}.json.tmp`, JSON.stringify(payload))
            renameSync(`${base}.json.tmp`, `${base}.json`)
          } catch {
            // monitoring must never break the host agent
          }
        }

        export const CatPet = async ({ directory }) => ({
          "session.created": async () => report("working", directory),
          "session.idle": async () => report("done", directory)
        })
        """
    }

    private static func piExtension() -> String {
        let queue = queueDirectory.appendingPathComponent(
            PetAgent.pi.rawValue,
            isDirectory: true
        ).path
        return """
        // \(pluginMarker)
        // Reports Pi lifecycle to RunCat. Safe to delete to uninstall.
        import { mkdirSync, renameSync, writeFileSync } from "node:fs"
        import { join } from "node:path"

        const QUEUE = \(jsString(queue))

        function report(state, ctx) {
          try {
            const cwd = (ctx && ctx.cwd) || process.cwd()
            const file =
              ctx && ctx.sessionManager && ctx.sessionManager.getSessionFile
                ? ctx.sessionManager.getSessionFile()
                : null
            mkdirSync(QUEUE, { recursive: true })
            const base = join(
              QUEUE,
              `${Math.floor(Date.now() / 1000)}-${process.pid}-${Math.random().toString(36).slice(2)}`
            )
            const env = [
              `TERM_PROGRAM=${process.env.TERM_PROGRAM || ""}`,
              `WARP_FOCUS_URL=${process.env.WARP_FOCUS_URL || ""}`,
              "TTY="
            ].join("\\n") + "\\n"
            writeFileSync(`${base}.env`, env)
            const payload = {
              agent: "pi",
              event: state,
              session_id: "pi:" + (file || cwd),
              cwd,
              label: cwd ? cwd.split("/").pop() : "Pi"
            }
            writeFileSync(`${base}.json.tmp`, JSON.stringify(payload))
            renameSync(`${base}.json.tmp`, `${base}.json`)
          } catch {
            // monitoring must never break the host agent
          }
        }

        export default function (pi) {
          pi.on("session_start", async (_event, ctx) => report("registered", ctx))
          pi.on("agent_start", async (_event, ctx) => report("working", ctx))
          pi.on("agent_end", async (_event, ctx) => report("done", ctx))
          pi.on("session_shutdown", async (_event, ctx) => report("done", ctx))
        }
        """
    }

    private static func jsString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    // MARK: - Codex config.toml

    private static func ensureCodexHooksEnabled(homeDirectory: URL) throws {
        let file = homeDirectory
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("config.toml")
        var text = ""
        if FileManager.default.fileExists(atPath: file.path) {
            text = try String(contentsOf: file, encoding: .utf8)
        }
        var lines = text.components(separatedBy: "\n")
        guard let featureIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "[features]"
        }) else {
            let prefix = text.isEmpty ? "" : (text.hasSuffix("\n") ? "\n" : "\n\n")
            let updated = text + prefix + "[features]\nhooks = true\n"
            if !text.isEmpty {
                _ = try backupIfPresent(file)
            }
            try write(Data(updated.utf8), to: file)
            return
        }

        var sectionEnd = lines.count
        if featureIndex + 1 < lines.count {
            for index in (featureIndex + 1)..<lines.count {
                if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                    sectionEnd = index
                    break
                }
            }
        }

        if featureIndex + 1 < sectionEnd {
            for index in (featureIndex + 1)..<sectionEnd {
                let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("hooks") else { continue }
                let parts = trimmed.split(separator: "=", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                guard parts.count == 2, parts[0] == "hooks" else { continue }
                if parts[1] == "true" { return }
                lines[index] = "hooks = true"
                _ = try backupIfPresent(file)
                try write(Data(lines.joined(separator: "\n").utf8), to: file)
                return
            }
        }

        lines.insert("hooks = true", at: featureIndex + 1)
        _ = try backupIfPresent(file)
        try write(Data(lines.joined(separator: "\n").utf8), to: file)
    }

    // MARK: - JSON / filesystem helpers

    private static func readJSONObjectIfPresent(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try readJSONObject(at: url)
    }

    private static func readJSONObject(at url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            throw InstallError.invalidConfig(url)
        }
        return root
    }

    private static func jsonData(_ object: [String: Any]) throws -> Data {
        do {
            var data = try JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys]
            )
            data.append(0x0A)
            return data
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }
    }

    private static func backupIfPresent(_ file: URL) throws -> URL? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let backup = file.appendingPathExtension("bak-\(formatter.string(from: Date()))")
        do {
            try FileManager.default.copyItem(at: file, to: backup)
            return backup
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }
    }

    private static func write(_ data: Data, to file: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: file, options: .atomic)
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }
    }
}
