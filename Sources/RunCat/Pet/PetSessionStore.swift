import Combine
import Foundation

@MainActor
final class PetSessionStore: ObservableObject {
    private static let busyStale: TimeInterval = 60 * 60
    private static let doneStale: TimeInterval = 12 * 60 * 60
    private static let minDoneDisplay: TimeInterval = 1.5

    @Published private(set) var view = PetViewState.idle

    private var sessions: [String: PetSession] = [:]
    private let persistenceURL: URL
    private let fileManager = FileManager.default

    var onSound: ((PetSoundKind) -> Void)?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let directory = base.appendingPathComponent("RunCat", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        persistenceURL = directory.appendingPathComponent("pet-sessions.json")
        load()
    }

    func apply(_ event: PetHookEvent) {
        guard !event.sessionId.isEmpty else { return }
        let id = "\(event.source.rawValue):\(event.sessionId)"
        let previous = sessions[id]
        let cwd = event.cwd.isEmpty ? (previous?.cwd ?? "") : event.cwd
        let label = event.label.isEmpty
            ? (previous?.label ?? petProjectName(cwd, fallback: event.source.displayName))
            : event.label
        let now = event.timestamp
        var sound: PetSoundKind?
        var changed = false

        func base(state: PetState) -> PetSession {
            PetSession(
                id: id,
                source: event.source,
                state: state,
                cwd: cwd,
                label: label,
                since: previous?.since ?? now,
                updatedAt: now,
                doneAt: nil,
                message: nil,
                bundleId: event.bundleId ?? previous?.bundleId,
                terminal: event.terminal ?? previous?.terminal
            )
        }

        switch event.kind {
        case .sessionStart:
            break

        case .promptSubmit:
            sessions[id] = base(state: .busy)
            sessions[id]?.since = now
            changed = true

        case .toolStart, .toolEnd:
            if previous?.state == .done { break }
            if var session = previous {
                session.state = .busy
                session.cwd = cwd
                session.label = label
                session.bundleId = event.bundleId ?? session.bundleId
                session.terminal = event.terminal ?? session.terminal
                session.updatedAt = now
                session.message = nil
                sessions[id] = session
            } else {
                sessions[id] = base(state: .busy)
            }
            changed = true

        case .activity:
            if var session = previous {
                session.state = .busy
                session.cwd = cwd
                session.label = label
                session.updatedAt = now
                session.message = nil
                sessions[id] = session
            } else {
                sessions[id] = base(state: .busy)
            }
            changed = true

        case .permissionRequest:
            let message = event.message
                ?? (event.toolName.map { "需要确认：\($0)" } ?? "需要你点确认")
            var session = base(state: .attention)
            session.message = message
            sessions[id] = session
            if previous?.state != .attention {
                sound = .attention
            }
            changed = true

        case .done:
            if previous?.state == .done { break }
            var session = base(state: .done)
            session.doneAt = now
            sessions[id] = session
            sound = .done
            changed = true

        case .interrupt, .sessionEnd:
            changed = sessions.removeValue(forKey: id) != nil
        }

        guard changed else { return }
        prune(now: now)
        recomputeView()
        save()
        if let sound {
            onSound?(sound)
        }
    }

    /// 一次只确认一个：优先处理最近的「等你确认」，其次才是「跑完了」。
    @discardableResult
    func acknowledge() -> PetSession? {
        let target = newest(.attention) ?? newest(.done)
        guard let target else { return nil }
        if target.state == .done {
            sessions.removeValue(forKey: target.id)
        } else {
            sessions[target.id]?.state = .busy
            sessions[target.id]?.message = nil
            sessions[target.id]?.updatedAt = Date()
        }
        recomputeView()
        save()
        return target
    }

    func clear() {
        guard !sessions.isEmpty else { return }
        sessions.removeAll()
        recomputeView()
        save()
    }

    func remove(id: String) {
        guard sessions.removeValue(forKey: id) != nil else { return }
        recomputeView()
        save()
    }

    var sessionCount: Int { sessions.count }

    private func newest(_ state: PetState) -> PetSession? {
        sessions.values
            .filter { $0.state == state }
            .max { $0.updatedAt < $1.updatedAt }
    }

    private func prune(now: Date) {
        for (id, session) in sessions {
            let age = now.timeIntervalSince(session.updatedAt)
            let limit = session.state == .done ? Self.doneStale : Self.busyStale
            if age > limit {
                sessions.removeValue(forKey: id)
            }
        }
    }

    private func recomputeView() {
        let all = Array(sessions.values)
        let attention = all.filter { $0.state == .attention }
        let done = all.filter { $0.state == .done }
        let busy = all.filter { $0.state == .busy }
        let labels = { (items: [PetSession]) in
            Array(Set(items.map(\.label))).sorted().joined(separator: "、")
        }

        if let session = attention.max(by: { $0.updatedAt < $1.updatedAt }) {
            view = PetViewState(
                state: .attention,
                text: attention.count > 1
                    ? "\(attention.count) 个会话等你点确认！"
                    : "「\(session.label)」要你点确认！",
                sub: attention.count == 1 ? (session.message ?? "") : labels(attention)
            )
            return
        }

        if let session = done.max(by: { $0.updatedAt < $1.updatedAt }) {
            let sub: String
            if done.count > 1 {
                sub = labels(done)
            } else if let doneAt = session.doneAt,
                      doneAt.timeIntervalSince(session.since) >= Self.minDoneDisplay {
                sub = "用时 \(petDurationText(doneAt.timeIntervalSince(session.since)))"
            } else {
                sub = ""
            }
            view = PetViewState(
                state: .done,
                text: done.count > 1
                    ? "\(done.count) 个会话跑完啦～"
                    : "「\(session.label)」跑完啦～",
                sub: sub
            )
            return
        }

        if !busy.isEmpty {
            view = PetViewState(
                state: .busy,
                text: busy.count > 1 ? "\(busy.count) 个会话在干活…" : "干活中…",
                sub: busy.count > 1 ? labels(busy) : ""
            )
            return
        }

        view = .idle
    }

    private func load() {
        guard let data = try? Data(contentsOf: persistenceURL),
              let decoded = try? JSONDecoder().decode([String: PetSession].self, from: data) else {
            return
        }
        sessions = decoded
        prune(now: Date())
        recomputeView()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        try? data.write(to: persistenceURL, options: .atomic)
    }
}
