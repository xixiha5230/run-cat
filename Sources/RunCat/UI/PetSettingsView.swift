import SwiftUI
import UniformTypeIdentifiers

struct PetSettingsView: View {
    @ObservedObject var controller: PetWindowController
    @ObservedObject var preferences: PetPreferences
    @State private var hookStatuses: [PetHookAgentStatus] = []
    @State private var hookMessage: String?
    @State private var skins: [PetSkin] = []
    @State private var skinMessage: String?

    init(controller: PetWindowController) {
        _controller = ObservedObject(wrappedValue: controller)
        _preferences = ObservedObject(wrappedValue: controller.preferences)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Toggle("启用桌面萌宠", isOn: $preferences.enabled)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("宠物大小")
                        Slider(value: $preferences.scale, in: 0.5...2.0, step: 0.05)
                        Text("\(Int((preferences.scale * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                            .foregroundStyle(.secondary)
                    }
                    Text("窗口和猫猫、气泡会一起缩放，并保持右下角位置。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("动画帧率")
                        Slider(value: $preferences.animationFPS, in: 15...120, step: 1)
                        Text("\(Int(preferences.animationFPS.rounded())) fps")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                            .foregroundStyle(.secondary)
                    }
                    Text("越高越顺滑，WindowServer 合成开销越高；默认 60 fps。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                skinSection

                HStack {
                    Picker("无活动后睡觉", selection: $preferences.sleepAfterSeconds) {
                        Text("从不").tag(0.0)
                        Text("1 分钟").tag(60.0)
                        Text("5 分钟").tag(300.0)
                        Text("10 分钟").tag(600.0)
                        Text("30 分钟").tag(1800.0)
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Toggle("静音提醒", isOn: $preferences.muted)
                        .toggleStyle(.checkbox)
                }
                Text("空闲或任务完成后计时；干活中、等你确认时不会进入睡眠。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button("回到右下角") { controller.placeNearPointer() }
                    Button("清除所有提醒") { controller.clearReminders() }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("状态演示").font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 8) {
                        Button("空闲") { controller.demo(.idle) }
                        Button("干活中") { controller.demo(.busy) }
                        Button("等你确认") { controller.demo(.attention) }
                        Button("跑完了") { controller.demo(.done) }
                        Button("睡觉") { controller.demo(.sleep) }
                    }
                    .controlSize(.small)
                    Text("每次演示 10 秒后自动恢复到真实状态。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if controller.catPetRunning {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("检测到 Cat Pet 仍在运行", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("为避免两个应用抢 hook 事件，RunCat 桌宠暂时不会接收事件。退出 Cat Pet 后会自动接管。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.orange.opacity(0.09))
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Agent Hooks").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if !hookStatuses.isEmpty {
                            Text("已启用 \(installedHookCount) / \(hookStatuses.count)")
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if installedHookCount < hookStatuses.count {
                            Button("全部安装") { installAllHooks() }
                                .controlSize(.small)
                        }
                    }

                    if hookStatuses.isEmpty {
                        Text("没有检测到已安装的 Agent。打开过对应 CLI 后再进来看即可。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 2) {
                            ForEach(hookStatuses) { status in
                                hookRow(status)
                            }
                        }
                        Text("会先备份原配置，只增删本应用的 hook；新开的 Agent 会话生效。")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let hookMessage {
                        Text(hookMessage)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )

                Text("内置安装器支持 Codex、Claude、Cursor、Gemini、opencode、Windsurf、Antigravity、Copilot、Kiro、Droid、Grok 和 Pi；也会兼容 Cat Pet 已经写入的 hook 队列。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
        }
        .onAppear {
            reloadSkins()
            refreshHooks()
        }
        .onChange(of: controller.skinRevision) { _ in
            reloadSkins()
        }
        .onChange(of: preferences.skinID) { _ in
            reloadSkins()
        }
    }

    // MARK: - 外观

    private var skinSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("外观").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("打开皮肤文件夹") { controller.revealSkinsFolder() }
                    .controlSize(.small)
                Button("导入…") { importSkin() }
                    .controlSize(.small)
                Button("导出当前…") { exportSkin() }
                    .controlSize(.small)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(skins) { skin in
                        skinCard(skin)
                    }
                    if skins.isEmpty {
                        Text("没有找到可用的皮肤包。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(height: 96)
                    }
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 8) {
                Text("皮肤包 = skin.json + 图片；每个状态用哪套动画都在包里定义。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重新加载") { reloadSkins(force: true) }
                    .controlSize(.small)
            }

            if let message = skinMessage ?? controller.skinError {
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(controller.skinError == nil ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func skinCard(_ skin: PetSkin) -> some View {
        let selected = preferences.skinID == skin.id
        return Button {
            preferences.skinID = skin.id
            skinMessage = nil
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                    if let image = SkinPreview.image(for: skin) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(6)
                    } else {
                        Image(systemName: "pawprint.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 92, height: 66)

                Text(skin.name)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Text(skin.author ?? skin.source.rawValue)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(width: 108)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? Palette.accent.opacity(0.12) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        selected ? Palette.accent.opacity(0.7) : Color.primary.opacity(0.08),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if skin.source == .user {
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([skin.root])
                }
                Button("删除这套皮肤", role: .destructive) {
                    deleteSkin(skin)
                }
            } else {
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([skin.root])
                }
            }
        }
        .help(skin.id)
    }

    private func reloadSkins(force: Bool = false) {
        if force {
            controller.reloadSkin(force: true)
        }
        skins = controller.skinList
    }

    private func importSkin() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip, .folder]
        panel.message = "选择皮肤文件夹或 .zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        skinMessage = controller.importSkin(from: url)
        skins = controller.skinList
    }

    private func exportSkin() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(controller.skinList.first(where: { $0.id == preferences.skinID })?.name ?? "PetSkin").zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        skinMessage = controller.exportCurrentSkin(to: url)
    }

    private func deleteSkin(_ skin: PetSkin) {
        do {
            try PetSkinStore.delete(skin: skin)
            if preferences.skinID == skin.id {
                preferences.skinID = PetSkinLoader.builtinID
            }
            controller.reloadSkin()
            skins = controller.skinList
            skinMessage = "已删除「\(skin.name)」"
        } catch {
            skinMessage = error.localizedDescription
        }
    }

    private var installedHookCount: Int {
        hookStatuses.filter(\.installed).count
    }

    @ViewBuilder
    private func hookRow(_ status: PetHookAgentStatus) -> some View {
        HStack(spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { status.installed },
                    set: { setHook(status.integration, enabled: $0) }
                )
            ) {
                Text(status.integration.displayName)
                    .font(.system(size: 11.5))
            }
            .toggleStyle(.checkbox)

            if !status.integration.supportsWaiting {
                Text("仅运行状态")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                    )
            }
            Spacer()
        }
        .frame(height: 23)
        .help(status.integration.note ?? status.integration.fileURL(
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        ).path)
    }

    private func refreshHooks() {
        hookStatuses = PetHookInstaller.detectedStatuses()
    }

    private func setHook(_ integration: PetHookIntegration, enabled: Bool) {
        do {
            if enabled {
                let result = try PetHookInstaller.install(integration)
                hookMessage = result.changed
                    ? "\(integration.displayName) 已启用，新会话生效。"
                    : "\(integration.displayName) 已经是最新状态。"
            } else {
                let result = try PetHookInstaller.uninstall(integration)
                hookMessage = result.changed
                    ? "\(integration.displayName) 已移除本应用的 hook。"
                    : "\(integration.displayName) 没有需要移除的 hook。"
            }
            refreshHooks()
        } catch {
            hookMessage = "\(integration.displayName)：\(error.localizedDescription)"
            refreshHooks()
        }
    }

    private func installAllHooks() {
        let results = PetHookInstaller.installDetected()
        let failures = results.compactMap { result -> String? in
            guard let error = result.error else { return nil }
            return "\(result.agent.displayName)：\(error)"
        }
        if failures.isEmpty {
            hookMessage = "已更新 \(results.count) 个 Agent 的 hooks，新会话生效。"
        } else {
            hookMessage = "有 \(failures.count) 个 Agent 安装失败：\(failures.joined(separator: "；"))"
        }
        refreshHooks()
    }
}

private enum SkinPreview {
    static func image(for skin: PetSkin) -> NSImage? {
        guard let part = skin.pack.parts["body"] ?? skin.pack.parts.values.first,
              let asset = part.asset else { return nil }
        switch asset {
        case .image(let path):
            return NSImage(contentsOf: skin.root.appendingPathComponent(path))
        case .sequence(let sequence):
            guard let path = sequence.files.first else { return nil }
            return NSImage(contentsOf: skin.root.appendingPathComponent(path))
        case .sheet(let sheet):
            guard let image = NSImage(contentsOf: skin.root.appendingPathComponent(sheet.file)),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return nil
            }
            let rect = CGRect(
                x: 0,
                y: 0,
                width: sheet.frameSize.width,
                height: sheet.frameSize.height
            )
            guard let cropped = cg.cropping(to: rect) else { return nil }
            return NSImage(cgImage: cropped, size: NSSize(width: rect.width, height: rect.height))
        }
    }
}
