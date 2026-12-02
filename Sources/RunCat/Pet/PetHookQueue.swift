import Foundation

enum PetHookEventDecoder {
    static func decode(
        payload: [String: Any],
        agentName: String,
        env: [String: String],
        timestamp: Date
    ) -> PetHookEvent? {
        let source = resolveAgent(payload: payload, directory: agentName)
        guard let rawEvent = firstString(payload, [
            "hook_event_name", "hookEventName", "event", "state", "kind", "agent_action_name"
        ]) else {
            return nil
        }

        let normalized = normalizeEvent(rawEvent)
        guard var kind = eventKind(normalized) else { return nil }

        if source == .cursor, normalized == "stop",
           firstString(payload, ["status"]) == "aborted" {
            kind = .interrupt
        }

        if kind == .permissionRequest {
            let notification = firstString(payload, ["notification_type", "notificationType"]) ?? ""
            if notification == "idle_prompt" || notification == "auth_success" {
                return nil
            }
            if source == .codex && isCodexAutoApproved(payload) {
                kind = .activity
            }
        }

        let cwd = firstString(payload, [
            "cwd", "working_directory", "workingDirectory",
            "workspace_root", "workspaceRoot", "directory"
        ]) ?? nestedCwd(payload) ?? workspaceRoot(payload) ?? ""

        let sessionId = firstString(payload, [
            "session_id", "sessionId", "conversation_id", "conversationId",
            "turn_id", "turnId", "thread_id", "threadId",
            "generation_id", "generationId", "trajectory_id", "trajectoryId", "session"
        ]) ?? (cwd.isEmpty ? "default" : cwd)

        let toolName = firstString(payload, ["tool_name", "toolName", "tool"])
            ?? nestedToolName(payload)
        let label = firstString(payload, ["label", "project", "project_name", "projectName"])
            ?? petProjectName(cwd, fallback: source.displayName)
        let message = firstString(payload, [
            "message", "user_message", "userMessage", "error_message", "errorMessage"
        ])
        let bundleId = firstString(payload, ["bundle_id", "bundleId", "bundle"])
            ?? source.fallbackBundleID

        let terminal = PetTerminalInfo(
            program: env["TERM_PROGRAM"].flatMap { $0.isEmpty ? nil : $0 },
            tty: env["TTY"].flatMap { $0.isEmpty ? nil : "\($0)" },
            focusUrl: env["WARP_FOCUS_URL"].flatMap { $0.isEmpty ? nil : $0 }
        )
        let hasTerminal = terminal.program != nil || terminal.tty != nil || terminal.focusUrl != nil

        return PetHookEvent(
            source: source,
            kind: kind,
            sessionId: sessionId,
            cwd: cwd,
            label: label,
            toolName: toolName,
            message: message,
            bundleId: bundleId,
            terminal: hasTerminal ? terminal : nil,
            timestamp: timestamp
        )
    }

    private static func resolveAgent(payload: [String: Any], directory: String) -> PetAgent {
        if let explicit = firstString(payload, ["agent", "source"]),
           let agent = PetAgent(rawValue: explicit.lowercased()) {
            return agent
        }
        let normalized = directory.lowercased().replacingOccurrences(of: "-", with: "")
        switch normalized {
        case "claudecode": return .claude
        case "githubcopilot": return .copilot
        case "kirocli": return .kiro
        case "factorydroid": return .droid
        case "grokbuild": return .grok
        default:
            return PetAgent(rawValue: normalized) ?? .generic
        }
    }

    private static func normalizeEvent(_ raw: String) -> String {
        raw.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func eventKind(_ name: String) -> PetEventKind? {
        switch name {
        case "sessionstart", "registered", "agentspawn":
            return .sessionStart
        case "userpromptsubmit", "promptsubmit", "beforesubmitprompt",
             "preuserprompt", "preinvocation", "beforeagent", "agentstart":
            return .promptSubmit
        case "pretooluse", "beforetool", "toolstart":
            return .toolStart
        case "posttooluse", "aftertool", "toolend", "posttoolusefailure",
             "aftershellexecution", "aftermcpexecution", "afterfileedit", "aftertabfileedit":
            return .toolEnd
        case "permissionrequest", "notification", "waiting":
            return .permissionRequest
        case "stop", "done", "afteragent", "postcascaderesponse", "sessionidle", "agentend":
            return .done
        case "interrupt":
            return .interrupt
        case "sessionend", "idle", "sessionshutdown":
            return .sessionEnd
        case "working", "activity", "beforemodel", "aftermodel",
             "afteragentresponse":
            return .activity
        default:
            return nil
        }
    }

    private static func isCodexAutoApproved(_ payload: [String: Any]) -> Bool {
        let mode = firstString(payload, ["permission_mode", "permissionMode"]) ?? ""
        if mode == "bypassPermissions" || mode == "dontAsk" {
            return true
        }
        guard let path = firstString(payload, ["transcript_path", "transcriptPath"]),
              let reviewer = readCodexApprovalsReviewer(path: path) else {
            return false
        }
        let value = reviewer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !value.isEmpty && value != "user"
    }

    /// 从 rollout JSONL 末尾向前找最近的 approvals_reviewer。
    /// Codex 的 PermissionRequest payload 在 auto_review 下也会触发，且 permission_mode
    /// 仍是 default，所以这里必须读 transcript。最多扫描末尾 4MB，和 Cat Pet 保持一致。
    private static func readCodexApprovalsReviewer(path: String) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return nil
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return nil }
        let maxScan: UInt64 = 4 * 1024 * 1024
        let start = size > maxScan ? size - maxScan : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false).reversed() {
            let line = String(line)
            guard line.contains("approvals_reviewer"),
                  let lineData = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData),
                  let record = object as? [String: Any],
                  let reviewer = reviewer(from: record) else {
                continue
            }
            return reviewer
        }
        return nil
    }

    private static func reviewer(from record: [String: Any]) -> String? {
        guard let payload = record["payload"] as? [String: Any] else { return nil }
        if record["type"] as? String == "event_msg",
           payload["type"] as? String == "thread_settings_applied" {
            let settings = (payload["thread_settings"] as? [String: Any])
                ?? (payload["threadSettings"] as? [String: Any])
            return settings.flatMap {
                firstString($0, ["approvals_reviewer", "approvalsReviewer"])
                    ?? firstString($0, ["requested_approvals_reviewer", "requestedApprovalsReviewer"])
            }
        }
        if record["type"] as? String == "turn_context" {
            return firstString(payload, ["approvals_reviewer", "approvalsReviewer"])
                ?? firstString(payload, ["requested_approvals_reviewer", "requestedApprovalsReviewer"])
        }
        return nil
    }

    private static func firstString(_ payload: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let value = payload[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func nestedCwd(_ payload: [String: Any]) -> String? {
        let nested = (payload["tool_input"] as? [String: Any])
            ?? (payload["toolInput"] as? [String: Any])
        return nested.flatMap { firstString($0, ["cwd", "working_directory", "workingDirectory"]) }
    }

    private static func nestedToolName(_ payload: [String: Any]) -> String? {
        let nested = (payload["tool_input"] as? [String: Any])
            ?? (payload["toolInput"] as? [String: Any])
        return nested.flatMap { firstString($0, ["tool_name", "name"]) }
    }

    private static func workspaceRoot(_ payload: [String: Any]) -> String? {
        for key in ["workspace_roots", "workspaceRoots", "workspacePaths"] {
            if let values = payload[key] as? [Any],
               let first = values.first(where: { $0 is String }) as? String,
               !first.isEmpty {
                return first
            }
        }
        return nil
    }
}

@MainActor
final class PetHookQueueWatcher {
    private var timer: Timer?
    private let roots: [URL]
    private let fileManager = FileManager.default
    private let onEvent: (PetHookEvent) -> Void

    private static let agents = PetAgent.allCases.map(\.rawValue) + ["generic"]

    init(onEvent: @escaping (PetHookEvent) -> Void) {
        self.onEvent = onEvent
        let temporary = URL(fileURLWithPath: "/tmp/cat-pet-codex-\(getuid())", isDirectory: true)
            .appendingPathComponent("hook-queue", isDirectory: true)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let local = base
            .appendingPathComponent("RunCat", isDirectory: true)
            .appendingPathComponent("hook-queue", isDirectory: true)
        roots = [temporary, local]
    }

    func start() {
        guard timer == nil else { return }
        for root in roots {
            try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drain()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        drain()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func drain() {
        for root in roots {
            for agent in Self.agents {
                drain(directory: root.appendingPathComponent(agent, isDirectory: true), agent: agent)
            }
        }
    }

    private func drain(directory: URL, agent: String) {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in files where url.pathExtension == "json" {
            let envURL = url.deletingPathExtension().appendingPathExtension("env")
            let env = parseEnv(at: envURL)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? Date()
            defer {
                try? fileManager.removeItem(at: url)
                try? fileManager.removeItem(at: envURL)
            }
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let payload = object as? [String: Any],
                  let event = PetHookEventDecoder.decode(
                    payload: payload,
                    agentName: agent,
                    env: env,
                    timestamp: modified
                  ) else {
                continue
            }
            onEvent(event)
        }
    }

    private func parseEnv(at url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let index = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<index])
            let value = String(line[line.index(after: index)...])
            if !key.isEmpty { result[key] = value }
        }
        return result
    }
}
