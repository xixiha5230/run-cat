import SwiftUI

struct PetSettingsView: View {
    @ObservedObject var controller: PetWindowController
    @ObservedObject var preferences: PetPreferences
    @State private var hookStatuses: [PetHookAgentStatus] = []
    @State private var hookMessage: String?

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
            refreshHooks()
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
