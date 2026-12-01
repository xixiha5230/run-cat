import Foundation

enum PetAgent: String, Codable, CaseIterable {
    case codex
    case cursor
    case claude
    case gemini
    case opencode
    case windsurf
    case antigravity
    case copilot
    case kiro
    case droid
    case grok
    case pi
    case generic

    var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .opencode: return "opencode"
        case .windsurf: return "Windsurf"
        case .antigravity: return "Antigravity"
        case .copilot: return "Copilot"
        case .kiro: return "Kiro"
        case .droid: return "Droid"
        case .grok: return "Grok"
        case .pi: return "Pi"
        case .generic: return "Agent"
        }
    }

    var fallbackBundleID: String? {
        switch self {
        case .codex: return "com.openai.codex"
        case .cursor: return "com.todesktop.230313mzl4w4u92"
        case .claude: return "com.anthropic.claudefordesktop"
        default: return nil
        }
    }
}

enum PetState: String, Codable {
    case idle
    case busy
    case done
    case attention
}

enum PetEventKind: String, Codable {
    case sessionStart
    case promptSubmit
    case toolStart
    case toolEnd
    case activity
    case permissionRequest
    case done
    case interrupt
    case sessionEnd
}

enum PetSoundKind {
    case done
    case attention
}

struct PetTerminalInfo: Codable, Equatable {
    var program: String?
    var tty: String?
    var focusUrl: String?
}

struct PetHookEvent {
    var source: PetAgent
    var kind: PetEventKind
    var sessionId: String
    var cwd: String
    var label: String
    var toolName: String?
    var message: String?
    var bundleId: String?
    var terminal: PetTerminalInfo?
    var timestamp: Date
}

struct PetSession: Codable, Identifiable {
    var id: String
    var source: PetAgent
    var state: PetState
    var cwd: String
    var label: String
    var since: Date
    var updatedAt: Date
    var doneAt: Date?
    var message: String?
    var bundleId: String?
    var terminal: PetTerminalInfo?
}

struct PetViewState: Equatable {
    var state: PetState = .idle
    var text: String = ""
    var sub: String = ""

    static let idle = PetViewState()
}

func petProjectName(_ cwd: String, fallback: String) -> String {
    let name = (cwd as NSString).lastPathComponent
    return name.isEmpty ? fallback : name
}

func petDurationText(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(interval.rounded()))
    if seconds < 60 { return "\(seconds) 秒" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) 分 \(seconds % 60) 秒" }
    return "\(minutes / 60) 小时 \(minutes % 60) 分"
}
