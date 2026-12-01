import SwiftUI

struct PetSettingsView: View {
    @ObservedObject var controller: PetWindowController
    @ObservedObject var preferences: PetPreferences
    @State private var hooksInstalled = PetHookInstaller.isCodexInstalled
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
                    Text("渲染方式").font(.system(size: 12, weight: .semibold))
                    Picker("渲染方式", selection: $preferences.renderer) {
                        ForEach(PetPreferences.Renderer.allCases) { renderer in
                            Text(renderer.title).tag(renderer)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text("完全复刻使用系统 WebKit 播放 Cat Pet 原版 CSS 动画；原生轻量使用 Core Animation，内存更低。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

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

                HStack {
                    Picker("空闲后睡觉", selection: $preferences.sleepAfterSeconds) {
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
                        Text("Codex Agent Hooks").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if hooksInstalled {
                            Label("已安装", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.green)
                        } else {
                            Button("安装 Codex Hooks") { installHooks() }
                                .controlSize(.small)
                        }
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

                Text("桌宠兼容 Cat Pet 已经安装的 hook 队列（Codex、Claude、Cursor 等），不需要重新配置；退出 Cat Pet 后可无缝接管。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
        }
        .onAppear {
            hooksInstalled = PetHookInstaller.isCodexInstalled
        }
    }

    private func installHooks() {
        do {
            let changed = try PetHookInstaller.installCodexHooks()
            hooksInstalled = true
            hookMessage = changed
                ? "已写入 ~/.codex/hooks.json（原文件已备份），新开的 Codex 会话生效。"
                : "Codex hooks 已经是最新状态。"
        } catch {
            hookMessage = error.localizedDescription
        }
    }
}
