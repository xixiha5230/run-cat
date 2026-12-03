import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private let monitor: SystemMonitor
    private let preferences: Preferences
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let adaBalanceStore: AdaBalanceStore?

    private var frames: [NSImage] = []
    private var animationView: RunnerAnimationView?
    private var menuBarScreenAsleep = false
    private var menuBarSessionActive = true
    private var menuBarAppHidden = false
    private let petPreferences = PetPreferences()
    private lazy var petController = PetWindowController(
        preferences: petPreferences,
        onOpenSettings: { [weak self] in self?.openSettings() },
        onContextMenu: { [weak self] in self?.showPetContextMenu() }
    )
    private var cancellables = Set<AnyCancellable>()

    init(monitor: SystemMonitor, preferences: Preferences) {
        self.monitor = monitor
        self.preferences = preferences
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.adaBalanceStore = AdaBalanceConfigurationLoader.load().map {
            AdaBalanceStore(configuration: $0)
        }
        super.init()

        configureStatusItem()
        rebuildFrames()
        bind()
        monitor.start(interval: preferences.refreshInterval)
        configurePopover()
        adaBalanceStore?.start()
        petController.start()

        if let demo = ProcessInfo.processInfo.environment["RUNCAT_PET_DEMO"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                MainActor.assumeIsolated {
                    switch demo {
                    case "idle": self?.petController.demo(.idle)
                    case "busy": self?.petController.demo(.busy)
                    case "attention": self?.petController.demo(.attention)
                    case "done": self?.petController.demo(.done)
                    case "sleep": self?.petController.demo(.sleep)
                    default: break
                    }
                }
            }
        }

        if ProcessInfo.processInfo.environment["RUNCAT_SHOW_POPOVER"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                MainActor.assumeIsolated {
                    self?.togglePopover()
                }
            }
        }
        if let window = ProcessInfo.processInfo.environment["RUNCAT_OPEN_WINDOW"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                MainActor.assumeIsolated {
                    switch window {
                    case "runner": self?.openRunner()
                    case "store": self?.openStore()
                    case "custom": self?.openCustom()
                    case "settings": self?.openSettings()
                    case "about": self?.openAbout()
                    default: break
                    }
                }
            }
        }
        if ProcessInfo.processInfo.environment["RUNCAT_SPEED_SWEEP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                MainActor.assumeIsolated { self?.preferences.speedMultiplier = 3 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
                MainActor.assumeIsolated { self?.preferences.speedMultiplier = 0.5 }
            }
        }
    }

    // MARK: - 状态栏

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)

        let animationView = RunnerAnimationView(frame: .zero)
        button.addSubview(animationView)
        self.animationView = animationView
    }

    private func bind() {
        monitor.$snapshot
            .sink { [weak self] snapshot in
                guard let self else { return }
                self.updateTitle(snapshot: snapshot)
                self.updateAnimationInterval()
                if self.popover.isShown {
                    self.refreshPopover(snapshot: snapshot)
                }
            }
            .store(in: &cancellables)

        preferences.$style
            .dropFirst()
            .sink { [weak self] style in self?.rebuildFrames(style: style) }
            .store(in: &cancellables)

        preferences.$useCustomFrames
            .dropFirst()
            .sink { [weak self] enabled in
                self?.rebuildFrames(useCustomFrames: enabled)
            }
            .store(in: &cancellables)

        preferences.$showCPUInMenuBar
            .dropFirst()
            .sink { [weak self] show in self?.updateTitle(show: show) }
            .store(in: &cancellables)

        preferences.$refreshInterval
            .dropFirst()
            .sink { [weak self] interval in self?.monitor.start(interval: interval) }
            .store(in: &cancellables)

        preferences.$speedMultiplier
            .dropFirst()
            .sink { [weak self] _ in
                // @Published 在 willSet 阶段发值，延后一拍再读，确保拿到新倍率。
                DispatchQueue.main.async { self?.updateAnimationInterval() }
            }
            .store(in: &cancellables)
        preferences.$speedMode
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateAnimationInterval() }
            }
            .store(in: &cancellables)
        preferences.$fixedLoad
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateAnimationInterval() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .customFramesDidChange)
            .sink { [weak self] _ in self?.rebuildFrames() }
            .store(in: &cancellables)

        adaBalanceStore?.$balance
            .sink { [weak self] _ in
                guard let self, self.popover.isShown else { return }
                self.refreshPopover()
            }
            .store(in: &cancellables)

        adaBalanceStore?.$lastError
            .sink { [weak self] _ in
                guard let self, self.popover.isShown else { return }
                self.refreshPopover()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didHideNotification)
            .sink { [weak self] _ in
                self?.menuBarAppHidden = true
                self?.updateMenuBarAnimationPause()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)
            .sink { [weak self] _ in
                self?.menuBarAppHidden = false
                self?.updateMenuBarAnimationPause()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in
                self?.menuBarScreenAsleep = true
                self?.updateMenuBarAnimationPause()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in
                self?.menuBarScreenAsleep = false
                self?.updateMenuBarAnimationPause()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
            .sink { [weak self] _ in
                self?.menuBarSessionActive = false
                self?.updateMenuBarAnimationPause()
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.menuBarSessionActive = true
                self?.updateMenuBarAnimationPause()
            }
            .store(in: &cancellables)
    }

    private func updateMenuBarAnimationPause() {
        let paused = menuBarScreenAsleep || !menuBarSessionActive || menuBarAppHidden
        animationView?.setPaused(paused)
    }

    /// 菜单栏 22pt 高，猫猫可见高度取 18pt（上下各留 2pt）。
    /// 图像按设计比例等比生成，所有风格、所有帧尺寸完全相同，不会变形或抖动。
    static var iconHeight: CGFloat {
        min(18, NSStatusBar.system.thickness - 4)
    }

    private func rebuildFrames(style: CatStyle? = nil, useCustomFrames: Bool? = nil) {
        let newFrames: [NSImage]
        if useCustomFrames ?? preferences.useCustomFrames {
            let custom = CustomFrameStore.loadImages(height: Self.iconHeight)
            if !custom.isEmpty {
                newFrames = custom
            } else {
                newFrames = CatRenderer.images(
                    style: style ?? preferences.style,
                    height: Self.iconHeight,
                    frames: 8
                )
            }
        } else {
            newFrames = CatRenderer.images(
                style: style ?? preferences.style,
                height: Self.iconHeight,
                frames: 8
            )
        }

        frames = newFrames
        guard !newFrames.isEmpty, let button = statusItem.button else { return }

        let size = newFrames.reduce(CGSize.zero) { partial, image in
            CGSize(
                width: max(partial.width, image.size.width),
                height: max(partial.height, image.size.height)
            )
        }
        let placeholder = NSImage(size: size)
        placeholder.isTemplate = true
        button.image = placeholder

        animationView?.setFrames(newFrames)
        animationView?.setInterval(frameInterval())
        updateAnimationFrame()
        DispatchQueue.main.async { [weak self] in self?.updateAnimationFrame() }
    }

    private func updateAnimationFrame() {
        guard let button = statusItem.button, let animationView else { return }
        button.layoutSubtreeIfNeeded()
        let rect = button.cell?.imageRect(forBounds: button.bounds) ?? .zero
        animationView.frame = rect
        animationView.isHidden = rect.isEmpty
    }

    private func updateTitle(show: Bool? = nil, snapshot: SystemSnapshot? = nil) {
        guard let button = statusItem.button else { return }
        if show ?? preferences.showCPUInMenuBar {
            let cpu = (snapshot ?? monitor.snapshot).cpu.total
            button.title = String(format: " %.0f%%", cpu)
        } else {
            button.title = ""
        }
        updateAnimationFrame()
        // 标题宽度变化后状态项会重新布局，再补一次以拿到最终 imageRect。
        DispatchQueue.main.async { [weak self] in self?.updateAnimationFrame() }
    }

    // MARK: - 动画

    private func frameInterval() -> TimeInterval {
        preferences.frameInterval(cpu: monitor.currentCPU)
    }

    private func updateAnimationInterval() {
        animationView?.setInterval(frameInterval())
    }

    // MARK: - 弹出面板

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true

        let host = NSHostingController(rootView: makePopoverView())
        host.view.layoutSubtreeIfNeeded()
        popover.contentViewController = host
        let fitting = host.view.fittingSize
        let width = fitting.width > 200 ? fitting.width : 302
        let height = fitting.height > 100 ? fitting.height : 448
        popover.contentSize = NSSize(width: width, height: height)
    }

    private func makePopoverView(snapshot: SystemSnapshot? = nil) -> PopoverView {
        PopoverView(
            snapshot: snapshot ?? monitor.snapshot,
            adaBalance: adaBalanceStore?.balance,
            adaBalanceEnabled: adaBalanceStore != nil,
            adaBalanceStatus: adaBalanceStore?.statusText,
            actions: makeActions()
        )
    }

    private func refreshPopover(snapshot: SystemSnapshot? = nil) {
        guard let host = popover.contentViewController as? NSHostingController<PopoverView> else { return }
        host.rootView = makePopoverView(snapshot: snapshot)
        updatePopoverSize(using: host)
    }

    /// 弹窗跟随左侧统计内容自动收放，避免固定尺寸留下空白。
    /// 只在变化超过 2pt 时调整，防止百分比个位数变化导致弹窗抖动。
    private func updatePopoverSize(using host: NSHostingController<PopoverView>) {
        let fitting = host.view.fittingSize
        guard fitting.width > 200, fitting.height > 100 else { return }
        let width = fitting.width.rounded(.up)
        let height = fitting.height.rounded(.up)
        guard abs(width - popover.contentSize.width) > 2
            || abs(height - popover.contentSize.height) > 2 else {
            return
        }
        popover.contentSize = NSSize(width: width, height: height)
    }

    private func makeActions() -> PopoverActions {
        PopoverActions(
            runner: { [weak self] in self?.openRunner() },
            store: { [weak self] in self?.openStore() },
            custom: { [weak self] in self?.openCustom() },
            activityMonitor: { [weak self] in
                self?.closePopover()
                StatusItemController.openActivityMonitor()
            },
            settings: { [weak self] in self?.openSettings() },
            about: { [weak self] in self?.openAbout() },
            openFramesFolder: { [weak self] in
                self?.closePopover()
                CustomFrameStore.sampleFramesIfNeeded()
                CustomFrameStore.revealInFinder()
            },
            more: { [weak self] in self?.showMoreMenu() },
            quit: {
                NSApp.terminate(nil)
            }
        )
    }

    private func openRunner() {
        closePopover()
        WindowManager.shared.show(
            id: "runner",
            title: "跑者",
            size: NSSize(width: 540, height: 520)
        ) {
            RunnerSettingsView(preferences: preferences, monitor: monitor)
        }
    }

    private func openStore() {
        closePopover()
        WindowManager.shared.show(
            id: "store",
            title: "猫猫商店",
            size: NSSize(width: 740, height: 430)
        ) {
            StoreView(preferences: preferences)
        }
    }

    private func openCustom() {
        closePopover()
        CustomFrameStore.ensureDirectory()
        WindowManager.shared.show(
            id: "custom",
            title: "自制跑者",
            size: NSSize(width: 540, height: 330)
        ) {
            CustomFramesView(preferences: preferences)
        }
    }

    private func openSettings() {
        closePopover()
        WindowManager.shared.show(
            id: "settings",
            title: "RunCat 设置",
            size: NSSize(width: 560, height: 470)
        ) {
            SettingsView(preferences: preferences, monitor: monitor, pet: petController)
        }
    }

    private func openAbout() {
        closePopover()
        WindowManager.shared.show(
            id: "about",
            title: "关于 RunCat",
            size: NSSize(width: 460, height: 400)
        ) {
            AboutView()
        }
    }

    private func closePopover() {
        popover.performClose(nil)
    }

    private func togglePopover() {
        if popover.isShown {
            closePopover()
            return
        }
        guard let button = statusItem.button else { return }
        monitor.persistHistory()
        adaBalanceStore?.refreshIfNeeded()
        refreshPopover()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(petMenuItem())
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 RunCat", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func showMoreMenu() {
        closePopover()
        let location = NSEvent.mouseLocation
        let menu = NSMenu()
        menu.addItem(petMenuItem())
        menu.addItem(.separator())
        let aboutItem = NSMenuItem(title: "关于 RunCat", action: #selector(menuOpenAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        let monitorItem = NSMenuItem(title: "打开活动监视器", action: #selector(menuOpenActivityMonitor), keyEquivalent: "")
        monitorItem.target = self
        menu.addItem(monitorItem)
        let framesItem = NSMenuItem(title: "打开自制帧文件夹", action: #selector(menuOpenFrames), keyEquivalent: "")
        framesItem.target = self
        menu.addItem(framesItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 RunCat", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        DispatchQueue.main.async {
            menu.popUp(positioning: nil, at: location, in: nil)
        }
    }

    private func showPetContextMenu() {
        let location = NSEvent.mouseLocation
        let menu = NSMenu()
        menu.addItem(petMenuItem())
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(
            title: "RunCat 设置…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)
        let quitItem = NSMenuItem(
            title: "退出 RunCat",
            action: #selector(menuQuit),
            keyEquivalent: ""
        )
        quitItem.target = self
        menu.addItem(quitItem)
        menu.popUp(positioning: nil, at: location, in: nil)
    }

    private func petMenuItem() -> NSMenuItem {
        let preferences = petController.preferences
        let root = NSMenuItem(title: "桌宠", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let toggle = NSMenuItem(
            title: preferences.enabled ? "隐藏桌宠" : "显示桌宠",
            action: #selector(menuTogglePet),
            keyEquivalent: ""
        )
        toggle.target = self
        submenu.addItem(toggle)

        let place = NSMenuItem(title: "回到右下角", action: #selector(menuPlacePet), keyEquivalent: "")
        place.target = self
        submenu.addItem(place)

        let scaleItem = NSMenuItem(title: "宠物缩放", action: nil, keyEquivalent: "")
        let scaleMenu = NSMenu()
        for value in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0] {
            let item = NSMenuItem(
                title: "\(Int(value * 100))%",
                action: #selector(menuSetPetScale(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = value
            item.state = abs(preferences.scale - value) < 0.001 ? .on : .off
            scaleMenu.addItem(item)
        }
        scaleItem.submenu = scaleMenu
        submenu.addItem(scaleItem)

        let mute = NSMenuItem(
            title: "静音提醒",
            action: #selector(menuTogglePetMute),
            keyEquivalent: ""
        )
        mute.target = self
        mute.state = preferences.muted ? .on : .off
        submenu.addItem(mute)

        let clear = NSMenuItem(title: "清除所有提醒", action: #selector(menuClearPet), keyEquivalent: "")
        clear.target = self
        submenu.addItem(clear)

        let demo = NSMenuItem(title: "状态演示", action: nil, keyEquivalent: "")
        let demoMenu = NSMenu()
        for (title, kind) in [
            ("干活中", "busy"),
            ("等你确认", "attention"),
            ("跑完了", "done"),
            ("睡觉", "sleep")
        ] {
            let item = NSMenuItem(title: title, action: #selector(menuDemoPet(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind
            demoMenu.addItem(item)
        }
        demo.submenu = demoMenu
        submenu.addItem(demo)

        root.submenu = submenu
        return root
    }

    @objc private func menuTogglePet() {
        petController.toggleEnabled()
    }

    @objc private func menuPlacePet() {
        petController.placeNearPointer()
    }

    @objc private func menuSetPetScale(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        petController.preferences.scale = PetPreferences.clampScale(value)
    }

    @objc private func menuTogglePetMute() {
        petController.preferences.muted.toggle()
    }

    @objc private func menuClearPet() {
        petController.clearReminders()
    }

    @objc private func menuDemoPet(_ sender: NSMenuItem) {
        guard let kind = sender.representedObject as? String else { return }
        switch kind {
        case "busy": petController.demo(.busy)
        case "attention": petController.demo(.attention)
        case "done": petController.demo(.done)
        case "sleep": petController.demo(.sleep)
        default: break
        }
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    @objc private func menuOpenAbout() {
        openAbout()
    }

    @objc private func menuOpenActivityMonitor() {
        StatusItemController.openActivityMonitor()
    }

    @objc private func menuOpenFrames() {
        CustomFrameStore.sampleFramesIfNeeded()
        CustomFrameStore.revealInFinder()
    }

    static func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.open(url)
    }

    /// 开发期心跳信息，仅在设置 RUNCAT_DIAGNOSTICS 环境变量时写入文件。
    var diagnosticSummary: String {
        let button = statusItem.button
        let windowFrame = popover.contentViewController?.view.window?.frame ?? .zero
        let animating = animationView.map { !$0.isHidden } ?? false
        let fps = 1.0 / max(frameInterval(), 0.001)
        return "frames=\(frames.count) fps=\(String(format: "%.1f", fps)) speed=\(String(format: "%.2f", preferences.speedMultiplier)) interval=\(String(format: "%.3f", frameInterval())) mode=\(preferences.speedMode.rawValue) button=\(button != nil) image=\(button?.image != nil) title=\"\(button?.title ?? "")\" anim=\(animating) popover=\(popover.isShown) size=\(Int(popover.contentSize.width))x\(Int(popover.contentSize.height)) window=\(Int(windowFrame.width))x\(Int(windowFrame.height)) pet=[\(petController.diagnosticSummary)] ada=[\(adaBalanceStore?.diagnosticSummary ?? "off")]"
    }

    /// 开发期：把真实 NSPopover 的内部渲染结果保存为 PNG，用于校验边距与裁切。
    func capturePopover(to path: String) {
        guard let host = popover.contentViewController?.view,
              let window = host.window,
              let root = window.contentView else {
            try? "no popover window".write(toFile: path + ".txt", atomically: true, encoding: .utf8)
            return
        }

        let geometry = """
        window=\(window.frame)
        root=\(root.frame)
        host=\(host.frame)
        hostSuper=\(String(describing: host.superview?.frame))
        safeArea=\(host.safeAreaInsets)
        """
        try? geometry.write(toFile: path + ".txt", atomically: true, encoding: .utf8)

        let bounds = root.bounds
        let scale = window.backingScaleFactor
        guard let context = CGContext(
            data: nil,
            width: Int(bounds.width * scale),
            height: Int(bounds.height * scale),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return }
        context.scaleBy(x: scale, y: scale)
        root.layer?.render(in: context)
        guard let cgImage = context.makeImage() else { return }
        let image = NSImage(cgImage: cgImage, size: bounds.size)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }

    func capturePet(to path: String) {
        petController.capturePet(to: path)
    }
}
