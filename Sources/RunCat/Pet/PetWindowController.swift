import AppKit
import Combine
import SwiftUI

@MainActor
final class PetUIState: ObservableObject {
    @Published var sleeping = false
    @Published var transientText: String?
}

enum PetDemoKind {
    case busy
    case attention
    case done
    case sleep
}

@MainActor
final class PetWindowController: ObservableObject {
    static let baseSize = CGSize(width: 240, height: 270)

    let store: PetSessionStore
    let preferences: PetPreferences
    let ui = PetUIState()

    @Published private(set) var catPetRunning = false

    private var panel: NSPanel?
    private var webRenderer: PetWebRenderer?
    private var watcher: PetHookQueueWatcher?
    private var cancellables = Set<AnyCancellable>()
    private var sleepTimer: Timer?
    private var mouseTimer: Timer?
    private var catPetCheckTimer: Timer?
    private var lastActivity = Date()
    private var forceSleep = false
    private var dragStartOrigin: CGPoint?
    private var isDragging = false
    private var webDragOrigin: CGPoint?
    private var patWorkItem: DispatchWorkItem?
    private let onOpenSettings: () -> Void
    private let onContextMenu: () -> Void

    init(
        preferences: PetPreferences,
        onOpenSettings: @escaping () -> Void,
        onContextMenu: @escaping () -> Void = {}
    ) {
        self.preferences = preferences
        self.onOpenSettings = onOpenSettings
        self.onContextMenu = onContextMenu
        self.store = PetSessionStore()
        self.watcher = PetHookQueueWatcher { [weak self] event in
            self?.store.apply(event)
        }

        store.onSound = { [weak self] kind in
            guard let self, !self.preferences.muted else { return }
            let name = kind == .done ? "Glass" : "Funk"
            NSSound(named: NSSound.Name(name))?.play()
        }

        bind()
    }

    func start() {
        guard preferences.enabled else {
            stop()
            return
        }
        showPanel()
        startTimers()
        syncHookWatcher()
    }

    func stop() {
        panel?.orderOut(nil)
        mouseTimer?.invalidate()
        mouseTimer = nil
        sleepTimer?.invalidate()
        sleepTimer = nil
        catPetCheckTimer?.invalidate()
        catPetCheckTimer = nil
        watcher?.stop()
    }

    func setEnabled(_ enabled: Bool) {
        preferences.enabled = enabled
    }

    func toggleEnabled() {
        preferences.enabled.toggle()
    }

    func placeNearPointer() {
        guard let panel else { return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = CGPoint(
            x: visible.maxX - panel.frame.width - 24,
            y: visible.minY + 12
        )
        panel.setFrameOrigin(origin)
        preferences.setPosition(origin.x, origin.y)
    }

    func clearReminders() {
        store.clear()
        forceSleep = false
        updateSleeping()
    }

    var diagnosticSummary: String {
        let text = store.view.text.replacingOccurrences(of: " ", with: "_")
        return "state=\(store.view.state.rawValue) sessions=\(store.sessionCount) sleeping=\(ui.sleeping) catPet=\(catPetRunning) text=\(text)"
    }

    func capturePet(to path: String) {
        if let webRenderer {
            webRenderer.snapshot(to: path)
        } else if let panel {
            WindowSnapshot.save(window: panel, to: path)
        }
    }

    func demo(_ kind: PetDemoKind) {
        let now = Date()
        var base = PetHookEvent(
            source: .codex,
            kind: .promptSubmit,
            sessionId: "demo",
            cwd: "/demo/my-project",
            label: "my-project",
            toolName: nil,
            message: nil,
            bundleId: "com.openai.codex",
            terminal: nil,
            timestamp: now
        )

        switch kind {
        case .busy:
            store.apply(base)
        case .attention:
            store.apply(base)
            base.kind = .permissionRequest
            base.toolName = "Bash"
            base.message = "需要你点确认"
            base.timestamp = now.addingTimeInterval(0.2)
            store.apply(base)
        case .done:
            base.timestamp = now.addingTimeInterval(-3)
            store.apply(base)
            base.kind = .done
            base.timestamp = now
            store.apply(base)
        case .sleep:
            store.clear()
            if let webRenderer {
                DispatchQueue.main.async {
                    webRenderer.sleepNow()
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.forceSleep = true
                    self?.updateSleeping()
                }
            }
            return
        }
        noteActivity()
    }

    // MARK: - Window

    private func bind() {
        preferences.$enabled
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                enabled ? self.start() : self.stop()
            }
            .store(in: &cancellables)

        preferences.$scale
            .dropFirst()
            .sink { [weak self] scale in
                self?.applyScale(scale)
            }
            .store(in: &cancellables)

        store.$view
            .dropFirst()
            .sink { [weak self] view in
                DispatchQueue.main.async {
                    self?.noteActivity()
                    self?.webRenderer?.update(view: view)
                }
            }
            .store(in: &cancellables)

        preferences.$sleepAfterSeconds
            .dropFirst()
            .sink { [weak self] seconds in
                self?.updateSleeping()
                self?.webRenderer?.update(sleepAfterSeconds: seconds)
            }
            .store(in: &cancellables)

        preferences.$renderer
            .dropFirst()
            .sink { [weak self] _ in
                self?.recreatePanel()
            }
            .store(in: &cancellables)
    }

    private func showPanel() {
        if panel == nil {
            createPanel()
        }
        guard let panel else { return }
        if preferences.x == nil || preferences.y == nil || !isSavedPositionVisible() {
            placeNearPointer()
        } else if let x = preferences.x, let y = preferences.y {
            panel.setFrameOrigin(CGPoint(x: x, y: y))
        }
        panel.orderFrontRegardless()
        panel.ignoresMouseEvents = false
        updateMouseRegion()
    }

    private func createPanel() {
        let scale = CGFloat(PetPreferences.clampScale(preferences.scale))
        let size = CGSize(
            width: Self.baseSize.width * scale,
            height: Self.baseSize.height * scale
        )
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false

        if preferences.renderer == .web {
            let renderer = PetWebRenderer(
                view: store.view,
                sleepAfterSeconds: preferences.sleepAfterSeconds,
                scale: preferences.scale
            )
            renderer.onClick = { [weak self] in
                self?.handleWebClick() ?? false
            }
            renderer.onMove = { [weak self] x, y in
                self?.webDragMoved(x, y)
            }
            renderer.onDragEnd = { [weak self] in
                self?.webDragEnded()
            }
            renderer.onContextMenu = { [weak self] in
                self?.onContextMenu()
            }
            renderer.webView.frame = CGRect(origin: .zero, size: size)
            renderer.webView.autoresizingMask = [.width, .height]
            panel.contentView = renderer.webView
            webRenderer = renderer
        } else {
            let interaction = PetInteraction(
                dragChanged: { [weak self] translation in
                    self?.dragChanged(translation)
                },
                dragEnded: { [weak self] translation in
                    self?.dragEnded(translation)
                },
                click: { [weak self] in
                    self?.handleClick()
                },
                openSettings: { [weak self] in
                    self?.onOpenSettings()
                },
                place: { [weak self] in
                    self?.placeNearPointer()
                }
            )
            let root = PetWindowView(
                store: store,
                preferences: preferences,
                ui: ui,
                interaction: interaction
            )
            panel.contentViewController = NSHostingController(rootView: root)
        }
        self.panel = panel
    }

    private func applyScale(_ scale: Double) {
        guard let panel else { return }
        let scale = CGFloat(PetPreferences.clampScale(scale))
        let size = CGSize(
            width: Self.baseSize.width * scale,
            height: Self.baseSize.height * scale
        )
        let old = panel.frame
        let origin = CGPoint(x: old.maxX - size.width, y: old.minY)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        webRenderer?.update(scale: Double(scale))
        preferences.setPosition(origin.x, origin.y)
        updateMouseRegion()
    }

    private func recreatePanel() {
        guard let old = panel else { return }
        let frame = old.frame
        old.orderOut(nil)
        panel = nil
        webRenderer = nil
        createPanel()
        panel?.setFrame(frame, display: true)
        panel?.orderFrontRegardless()
        updateMouseRegion()
    }

    private func isSavedPositionVisible() -> Bool {
        guard let panel, let x = preferences.x, let y = preferences.y else { return false }
        let frame = CGRect(x: x, y: y, width: panel.frame.width, height: panel.frame.height)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.contains { $0.visibleFrame.contains(center) }
    }

    private func startTimers() {
        if sleepTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateSleeping()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            sleepTimer = timer
        }
        if mouseTimer == nil {
            let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateMouseRegion()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            mouseTimer = timer
        }
        if catPetCheckTimer == nil {
            let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncHookWatcher()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            catPetCheckTimer = timer
        }
    }

    private func updateMouseRegion() {
        guard let panel, panel.isVisible, !isDragging else { return }
        let pointer = NSEvent.mouseLocation
        let frame = panel.frame
        let scale = CGFloat(preferences.scale)
        let catRect = CGRect(
            x: frame.midX - 100 * scale,
            y: frame.minY,
            width: 200 * scale,
            height: 165 * scale
        )
        let hasBubble = ui.transientText != nil
            || !(store.view.text.isEmpty && store.view.sub.isEmpty)
        let bubbleRect = CGRect(
            x: frame.minX,
            y: frame.maxY - 120 * scale,
            width: frame.width,
            height: 120 * scale
        )
        let interactive = catRect.contains(pointer) || (hasBubble && bubbleRect.contains(pointer))
        let ignore = !interactive
        if panel.ignoresMouseEvents != ignore {
            panel.ignoresMouseEvents = ignore
        }
    }

    private func dragChanged(_ translation: CGSize) {
        guard let panel else { return }
        if dragStartOrigin == nil {
            dragStartOrigin = panel.frame.origin
            isDragging = true
            panel.ignoresMouseEvents = false
        }
        guard let start = dragStartOrigin else { return }
        panel.setFrameOrigin(
            CGPoint(
                x: start.x + translation.width,
                y: start.y - translation.height
            )
        )
    }

    private func dragEnded(_ translation: CGSize) {
        dragChanged(translation)
        if let panel {
            preferences.setPosition(panel.frame.minX, panel.frame.minY)
        }
        dragStartOrigin = nil
        isDragging = false
    }

    // MARK: - Interaction

    private func handleClick() {
        noteActivity()
        if let session = store.acknowledge() {
            focus(session)
        } else {
            pat()
        }
    }

    private func handleWebClick() -> Bool {
        noteActivity()
        if let session = store.acknowledge() {
            focus(session)
            return true
        }
        return false
    }

    private func webDragMoved(_ x: CGFloat, _ y: CGFloat) {
        guard let panel else { return }
        if webDragOrigin == nil {
            webDragOrigin = panel.frame.origin
            panel.ignoresMouseEvents = false
        }
        guard let origin = webDragOrigin else { return }
        panel.setFrameOrigin(
            CGPoint(
                x: origin.x + x,
                y: origin.y - y
            )
        )
    }

    private func webDragEnded() {
        if let panel {
            preferences.setPosition(panel.frame.minX, panel.frame.minY)
        }
        webDragOrigin = nil
        updateMouseRegion()
    }

    private func focus(_ session: PetSession) {
        if let focusUrl = session.terminal?.focusUrl,
           let url = URL(string: focusUrl) {
            NSWorkspace.shared.open(url)
            return
        }

        let nativeId = String(session.id.dropFirst(session.source.rawValue.count + 1))
        if session.source == .codex,
           let escaped = nativeId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "codex://threads/\(escaped)") {
            NSWorkspace.shared.open(url)
            return
        }

        if let bundleId = session.bundleId ?? session.source.fallbackBundleID {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
                app.activate(options: [.activateIgnoringOtherApps])
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    private func pat() {
        let words = ["喵～", "喵？", "呼噜呼噜…", "摸摸头 ♡", "喵呜！"]
        patWorkItem?.cancel()
        ui.transientText = words.randomElement() ?? "喵～"
        let work = DispatchWorkItem { [weak self] in
            self?.ui.transientText = nil
        }
        patWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func noteActivity() {
        lastActivity = Date()
        forceSleep = false
        updateSleeping()
    }

    private func updateSleeping() {
        let idleEnough: Bool
        if forceSleep {
            idleEnough = true
        } else if preferences.sleepAfterSeconds > 0 {
            idleEnough = Date().timeIntervalSince(lastActivity) >= preferences.sleepAfterSeconds
        } else {
            idleEnough = false
        }
        ui.sleeping = store.view.state == .idle && idleEnough
    }

    private func syncHookWatcher() {
        catPetRunning = Self.isCatPetRunning
        guard preferences.enabled else {
            watcher?.stop()
            return
        }
        if catPetRunning {
            watcher?.stop()
        } else {
            watcher?.start()
        }
    }

    private static var isCatPetRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            let name = app.localizedName?.lowercased() ?? ""
            let bundle = app.bundleIdentifier?.lowercased() ?? ""
            return name == "cat pet" || bundle.contains("cat-pet") || bundle.contains("catpet")
        }
    }
}
