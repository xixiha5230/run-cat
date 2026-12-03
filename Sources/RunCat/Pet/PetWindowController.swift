import AppKit
import Combine

@MainActor
final class PetUIState: ObservableObject {
    @Published var sleeping = false
    @Published var transientText: String?
}

enum PetDemoKind {
    case idle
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
    @Published private(set) var skinRevision = 0
    @Published private(set) var skinError: String?

    private var panel: NSPanel?
    private var canvas: PetCanvasView?
    private var activeSkin: PetSkin
    private var skinWatcher: PetSkinWatcher?
    private var skinReloadPending = false
    private var watcher: PetHookQueueWatcher?
    private var cancellables = Set<AnyCancellable>()
    private var sleepTimer: Timer?
    private var mouseTimer: Timer?
    private var catPetCheckTimer: Timer?
    private var lastActivity = Date()
    private var demoView: PetViewState?
    private var demoSleeping = false
    private var demoResetWorkItem: DispatchWorkItem?
    private var sessionActive = true
    private var screensAwake = true
    private var appHidden = false
    private var isDragging = false
    private var patWorkItem: DispatchWorkItem?
    private static let demoDuration: TimeInterval = 10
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
        self.activeSkin = PetSkinLoader.preferredSkin(id: preferences.skinID)
        self.store = PetSessionStore()
        self.store.remove(id: "codex:demo")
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
        startSkinWatcher()
        if ProcessInfo.processInfo.environment["RUNCAT_PET_POKE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.canvas?.playHappy()
            }
        }
    }

    func stop() {
        resetDemo()
        panel?.orderOut(nil)
        mouseTimer?.invalidate()
        mouseTimer = nil
        sleepTimer?.invalidate()
        sleepTimer = nil
        catPetCheckTimer?.invalidate()
        catPetCheckTimer = nil
        watcher?.stop()
        skinWatcher?.stop()
        skinWatcher = nil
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
        resetDemo()
        store.clear()
        noteActivity()
    }

    var diagnosticSummary: String {
        let view = effectiveView
        let text = view.text.replacingOccurrences(of: " ", with: "_")
        let frame = panel?.frame ?? .zero
        return "state=\(view.state.rawValue) sessions=\(store.sessionCount) sleeping=\(effectiveSleeping) catPet=\(catPetRunning) skin=\(activeSkin.id):\(activeSkin.pack.revision) scale=\(preferences.scale) canvasScale=\(canvas?.scale ?? -1) panel=\(Int(frame.width))x\(Int(frame.height)) text=\(text) anim=[\(canvas?.animationDiagnostics ?? "off")]"
    }

    func capturePet(to path: String) {
        if let panel {
            WindowSnapshot.save(window: panel, to: path)
        }
    }

    func demo(_ kind: PetDemoKind) {
        noteActivity()
        demoResetWorkItem?.cancel()
        switch kind {
        case .idle:
            demoView = .idle
            demoSleeping = false
        case .busy:
            demoView = PetViewState(state: .busy, text: "干活中…", sub: "")
            demoSleeping = false
        case .attention:
            demoView = PetViewState(
                state: .attention,
                text: "「my-project」要你点确认！",
                sub: "需要你点确认"
            )
            demoSleeping = false
        case .done:
            demoView = PetViewState(
                state: .done,
                text: "「my-project」跑完啦～",
                sub: "用时 3 秒"
            )
            demoSleeping = false
        case .sleep:
            demoView = .idle
            demoSleeping = true
        }
        let demoStart = CACurrentMediaTime()
        applyCurrentPetState()
        updateMouseRegion()
        freezeForDebugIfNeeded(since: demoStart)

        let work = DispatchWorkItem { [weak self] in
            self?.resetDemo()
        }
        demoResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.demoDuration, execute: work)
    }

    /// 调试用：`RUNCAT_PET_FREEZE=<秒>` 把演示状态冻结在切换后第 t 秒，便于和原版逐帧对照。
    private func freezeForDebugIfNeeded(since start: CFTimeInterval) {
        guard let raw = ProcessInfo.processInfo.environment["RUNCAT_PET_FREEZE"],
              let offset = Double(raw),
              let layer = panel?.contentView?.layer else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            // 以本次状态切换安装的动画起点为 t=0（气泡入场或状态动画），与 CSS 的 currentTime 对齐。
            var anchor: CFTimeInterval?
            func scan(_ l: CALayer) {
                for key in l.animationKeys() ?? [] where key.hasPrefix("skin.state") {
                    if let begin = l.animation(forKey: key)?.beginTime {
                        anchor = min(anchor ?? begin, begin)
                    }
                }
                l.sublayers?.forEach(scan)
            }
            scan(layer)
            let local = layer.convertTime((anchor ?? start) + offset, from: nil)
            layer.speed = 0
            layer.timeOffset = local
        }
    }

    // MARK: - Window

    private func bind() {
        preferences.$enabled
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.start()
                } else {
                    self.stop()
                }
            }
            .store(in: &cancellables)

        preferences.$scale
            .dropFirst()
            .sink { [weak self] scale in
                self?.applyScale(scale)
            }
            .store(in: &cancellables)

        preferences.$animationFPS
            .dropFirst()
            .sink { [weak self] fps in
                self?.canvas?.animationFPS = fps
            }
            .store(in: &cancellables)

        preferences.$skinID
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.reloadSkin()
                }
            }
            .store(in: &cancellables)

        store.$view
            .dropFirst()
            .sink { [weak self] view in
                DispatchQueue.main.async {
                    self?.noteActivity()
                    self?.applyCurrentPetState()
                }
            }
            .store(in: &cancellables)

        preferences.$sleepAfterSeconds
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateSleeping()
                }
            }
            .store(in: &cancellables)

        ui.$sleeping
            .dropFirst()
            .sink { [weak self] _ in
                // @Published 在 willSet 阶段发值，延后一拍读 effectiveSleeping。
                DispatchQueue.main.async {
                    self?.applyCurrentPetState()
                }
            }
            .store(in: &cancellables)

        ui.$transientText
            .dropFirst()
            .sink { [weak self] text in
                self?.canvas?.transientText = text
                if text != nil {
                    self?.canvas?.playHappy()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didHideNotification)
            .sink { [weak self] _ in
                self?.appHidden = true
                self?.suspendPet()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)
            .sink { [weak self] _ in
                self?.appHidden = false
                self?.resumePetIfPossible()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in
                self?.screensAwake = false
                self?.suspendPet()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in
                self?.screensAwake = true
                self?.resumePetIfPossible()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
            .sink { [weak self] _ in
                self?.sessionActive = false
                self?.suspendPet()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.sessionActive = true
                self?.resumePetIfPossible()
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
        let size = scaledSize(for: activeSkin, scale: scale)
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
        // 内容视图用 performDrag 交给 Window Server 移动。
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false

        let canvas = PetCanvasView(frame: CGRect(origin: .zero, size: size), skin: activeSkin)
        canvas.autoresizingMask = [.width, .height]
        canvas.scale = scale
        canvas.animationFPS = preferences.animationFPS
        canvas.apply(view: effectiveView)
        canvas.sleeping = effectiveSleeping
        canvas.transientText = ui.transientText
        canvas.onClick = { [weak self] in self?.handleClick() }
        canvas.onDragBegan = { [weak self] in self?.dragBegan() }
        canvas.onDragEnded = { [weak self] in self?.dragEnded() }
        canvas.onContextMenu = { [weak self] in self?.onContextMenu() }
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: panel)
            .sink { [weak self, weak panel] _ in
                guard let panel else { return }
                if panel.occlusionState.contains(.visible) {
                    self?.canvas?.setAnimationsPaused(false)
                } else {
                    self?.canvas?.setAnimationsPaused(true)
                }
            }
            .store(in: &cancellables)
        panel.contentView = canvas
        self.canvas = canvas
        self.panel = panel
    }

    private func applyScale(_ value: Double) {
        guard let panel else { return }
        let scale = CGFloat(PetPreferences.clampScale(value))
        let size = scaledSize(for: activeSkin, scale: scale)
        let old = panel.frame
        let origin = CGPoint(x: old.maxX - size.width, y: old.minY)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        canvas?.frame = CGRect(origin: .zero, size: size)
        canvas?.scale = scale
        preferences.setPosition(origin.x, origin.y)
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
            let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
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
        let stage = activeSkin.pack.stage
        let contentWidth = stage.contentBox.width * scale
        let contentHeight = stage.contentBox.height * scale
        let catRect = CGRect(
            x: frame.midX - contentWidth / 2,
            y: frame.minY + stage.contentBottom * scale,
            width: contentWidth,
            height: contentHeight
        )
        let hasBubble = ui.transientText != nil
            || !(effectiveView.text.isEmpty && effectiveView.sub.isEmpty)
        let bubbleRect = CGRect(
            x: frame.minX,
            y: frame.maxY - stage.size.height * scale * 0.5,
            width: frame.width,
            height: stage.size.height * scale * 0.5
        )
        let interactive = catRect.contains(pointer) || (hasBubble && bubbleRect.contains(pointer))
        let ignore = !interactive
        if panel.ignoresMouseEvents != ignore {
            panel.ignoresMouseEvents = ignore
        }
    }

    private func dragBegan() {
        guard let panel else { return }
        isDragging = true
        panel.ignoresMouseEvents = false
    }

    private func dragEnded() {
        guard let panel else { return }
        preferences.setPosition(panel.frame.minX, panel.frame.minY)
        isDragging = false
        updateMouseRegion()
        if skinReloadPending {
            skinReloadPending = false
            reloadSkin()
        }
    }

    // MARK: - Interaction

    private func handleClick() {
        let wasSleeping = effectiveSleeping
        noteActivity()
        if wasSleeping {
            canvas?.playInteraction("wake")
        }
        if demoView != nil {
            pat()
            return
        }
        if let session = store.acknowledge() {
            focus(session)
        } else {
            pat()
        }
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
        updateSleeping()
    }

    private func updateSleeping() {
        let state = store.view.state
        let canSleep = state == .idle || state == .done
        let next = canSleep
            && preferences.sleepAfterSeconds > 0
            && Date().timeIntervalSince(lastActivity) >= preferences.sleepAfterSeconds
        guard ui.sleeping != next else { return }
        ui.sleeping = next
    }

    private var effectiveView: PetViewState {
        demoView ?? store.view
    }

    private var effectiveSleeping: Bool {
        demoSleeping || ui.sleeping
    }

    private func applyCurrentPetState() {
        canvas?.apply(view: effectiveView)
        canvas?.sleeping = effectiveSleeping
    }

    private func suspendPet() {
        canvas?.setAnimationsPaused(true)
        panel?.orderOut(nil)
        mouseTimer?.invalidate()
        mouseTimer = nil
        sleepTimer?.invalidate()
        sleepTimer = nil
        catPetCheckTimer?.invalidate()
        catPetCheckTimer = nil
        watcher?.stop()
    }

    private func resumePetIfPossible() {
        guard preferences.enabled, sessionActive, screensAwake, !appHidden, let panel else { return }
        panel.orderFrontRegardless()
        canvas?.setAnimationsPaused(false)
        updateMouseRegion()
        startTimers()
        syncHookWatcher()
    }

    private func resetDemo() {
        demoResetWorkItem?.cancel()
        demoResetWorkItem = nil
        guard demoView != nil || demoSleeping else { return }
        demoView = nil
        demoSleeping = false
        applyCurrentPetState()
        updateMouseRegion()
    }

    // MARK: - 皮肤

    var skinList: [PetSkin] { PetSkinLoader.allSkins() }

    func reloadSkin(force: Bool = false) {
        let skin = PetSkinLoader.preferredSkin(id: preferences.skinID)
        if !force, skin.id == activeSkin.id, skin.pack.revision == activeSkin.pack.revision {
            return
        }
        skinError = preferences.skinID == skin.id ? nil : "找不到皮肤 \(preferences.skinID)，已回退到 \(skin.name)"
        activeSkin = skin
        skinRevision += 1
        startSkinWatcher()
        guard let panel, let canvas else { return }
        let scale = CGFloat(PetPreferences.clampScale(preferences.scale))
        let size = scaledSize(for: skin, scale: scale)
        let old = panel.frame
        let origin = CGPoint(x: old.maxX - size.width, y: old.minY)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        canvas.frame = CGRect(origin: .zero, size: size)
        canvas.setSkin(skin)
        canvas.scale = scale
        preferences.setPosition(origin.x, origin.y)
        updateMouseRegion()
    }

    func revealSkinsFolder() {
        try? FileManager.default.createDirectory(
            at: PetSkinLoader.userRoot,
            withIntermediateDirectories: true
        )
        NSWorkspace.shared.open(PetSkinLoader.userRoot)
    }

    func importSkin(from url: URL) -> String? {
        do {
            let skin = try PetSkinStore.importPack(from: url)
            preferences.skinID = skin.id
            reloadSkin()
            return "已导入「\(skin.name)」"
        } catch {
            return error.localizedDescription
        }
    }

    func exportCurrentSkin(to url: URL) -> String? {
        do {
            try PetSkinStore.export(activeSkin, to: url)
            return "已导出到 \(url.path)"
        } catch {
            return error.localizedDescription
        }
    }

    private func scaledSize(for skin: PetSkin, scale: CGFloat) -> CGSize {
        CGSize(
            width: skin.pack.stage.size.width * scale,
            height: skin.pack.stage.size.height * scale
        )
    }

    private func startSkinWatcher() {
        skinWatcher?.stop()
        let userPath = PetSkinLoader.userRoot
            .appendingPathComponent(preferences.skinID, isDirectory: true)
        let builtinPath = PetSkinLoader.builtinRoot?
            .appendingPathComponent(preferences.skinID, isDirectory: true)
        let path: URL
        if FileManager.default.fileExists(atPath: userPath.path) {
            path = userPath
        } else if let builtinPath, FileManager.default.fileExists(atPath: builtinPath.path) {
            path = builtinPath
        } else {
            path = activeSkin.root
        }
        skinWatcher = PetSkinWatcher(path: path.path) { [weak self] in
            guard let self else { return }
            if self.isDragging {
                self.skinReloadPending = true
            } else {
                self.reloadSkin()
            }
        }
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
