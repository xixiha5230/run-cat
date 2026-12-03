import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var pet: PetWindowController

    @State private var launchAtLogin = false
    @State private var launchError: String?
    @State private var selectedTab = "general"

    var body: some View {
        TabView(selection: $selectedTab) {
            general
                .tabItem { Label("通用", systemImage: "gearshape") }
                .tag("general")

            RunnerSettingsView(preferences: preferences, monitor: monitor)
                .tabItem { Label("跑者", systemImage: "pawprint") }
                .tag("runner")

            PetSettingsView(controller: pet)
                .tabItem { Label("桌宠", systemImage: "cat") }
                .tag("pet")

            AboutView()
                .tabItem { Label("关于", systemImage: "info.circle") }
                .tag("about")
        }
        .frame(width: 560, height: 470)
        .onAppear {
            launchAtLogin = preferences.isLaunchAtLoginEnabled
            if let tab = ProcessInfo.processInfo.environment["RUNCAT_SETTINGS_TAB"],
               !tab.isEmpty {
                selectedTab = tab
            }
        }
        .alert(
            "无法修改登录项",
            isPresented: Binding(
                get: { launchError != nil },
                set: { if !$0 { launchError = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(launchError ?? "")
        }
    }

    private var general: some View {
        Form {
            Section("菜单栏") {
                Toggle("显示 CPU 百分比", isOn: $preferences.showCPUInMenuBar)
                Picker("刷新间隔", selection: $preferences.refreshInterval) {
                    Text("0.5 秒").tag(0.5)
                    Text("1 秒").tag(1.0)
                    Text("2 秒").tag(2.0)
                    Text("5 秒").tag(5.0)
                }
                .pickerStyle(.menu)
            }

            Section("启动") {
                Toggle(
                    "登录时自动启动",
                    isOn: Binding(
                        get: { launchAtLogin },
                        set: { newValue in
                            if let error = preferences.setLaunchAtLogin(newValue) {
                                launchError = error
                                launchAtLogin = preferences.isLaunchAtLoginEnabled
                            } else {
                                launchAtLogin = newValue
                            }
                        }
                    )
                )
            }

            Section("自制跑者") {
                Toggle("在菜单栏使用自制帧", isOn: $preferences.useCustomFrames)
                HStack {
                    Button("打开自制帧文件夹") {
                        CustomFrameStore.sampleFramesIfNeeded()
                        CustomFrameStore.revealInFinder()
                    }
                    Spacer()
                    Text("\(CustomFrameStore.frameURLs().count) 帧")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }
}

struct RunnerSettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CatPreview(style: preferences.style, interval: frameInterval, height: 150)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                    )

                HStack(spacing: 8) {
                    Text(String(format: "当前节奏 %.1f 帧/秒", 1 / max(frameInterval, 0.001)))
                        .monospacedDigit()
                    Spacer()
                    Text(preferences.speedMode == .followCPU
                         ? "跟随 CPU \(Int(load.rounded()))%"
                         : "固定负载 \(Int(load.rounded()))%")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 10.5))

                VStack(alignment: .leading, spacing: 8) {
                    Text("猫猫风格").font(.system(size: 12, weight: .semibold))
                    Picker("猫猫风格", selection: $preferences.style) {
                        ForEach(CatStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(preferences.style.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("跑步节奏").font(.system(size: 12, weight: .semibold))
                    Picker("速度模式", selection: $preferences.speedMode) {
                        ForEach(Preferences.SpeedMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if preferences.speedMode == .fixed {
                        HStack(spacing: 10) {
                            Text("模拟负载")
                            Slider(value: $preferences.fixedLoad, in: 0...100)
                            Text("\(Int(preferences.fixedLoad))%")
                                .monospacedDigit()
                                .frame(width: 38, alignment: .trailing)
                                .foregroundStyle(.secondary)
                        }
                        Text("固定速度模式下，菜单栏的小猫会忽略 CPU 占用；切回「跟随 CPU」即可随负载加速。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    Text("速度倍率")
                    Slider(value: $preferences.speedMultiplier, in: 0.5...3)
                    Text(String(format: "%.1fx", preferences.speedMultiplier))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                        .foregroundStyle(.secondary)
                }

                Text("CPU 占用越高，猫跑得越快；占用 0% 时会慢悠悠地走。速度倍率可以整体调快或调慢。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
        }
    }

    private var load: Double {
        preferences.effectiveLoad(cpu: monitor.snapshot.cpu.total)
    }

    private var frameInterval: TimeInterval {
        preferences.frameInterval(cpu: monitor.snapshot.cpu.total)
    }
}
