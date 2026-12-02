import SwiftUI

struct PopoverActions {
    var runner: () -> Void = {}
    var store: () -> Void = {}
    var custom: () -> Void = {}
    var activityMonitor: () -> Void = {}
    var settings: () -> Void = {}
    var about: () -> Void = {}
    var openFramesFolder: () -> Void = {}
    var more: () -> Void = {}
    var quit: () -> Void = {}

    static let noop = PopoverActions()
}

struct PopoverView: View {
    var snapshot: SystemSnapshot
    var adaBalance: AdaBalanceSnapshot? = nil
    var adaBalanceEnabled: Bool = false
    var adaBalanceStatus: String? = nil
    var actions: PopoverActions = .noop
    var previewMode: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // 不锁死宽度：左侧统计卡片按文案自适应，控制器读取 fittingSize 同步 NSPopover 尺寸。
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                statsCard
                actionColumn
            }
            if adaBalanceEnabled {
                adaFooter
            }
        }
        .padding(8)
        .background(PopoverBackground())
    }

    // MARK: - 左侧统计

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            cpuRow
            separator
            memoryRow
            separator
            storageRow
            separator
            batteryRow
            separator
            networkRow
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.card(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.stroke(colorScheme), lineWidth: 1)
        )
    }

    /// 隐藏余额入口：贴底一行，横跨左右两列，不占左侧统计项。
    private var adaFooter: some View {
        VStack(spacing: 4) {
            Rectangle()
                .fill(Palette.stroke(colorScheme))
                .frame(height: 1)

            HStack(spacing: 5) {
                Image(systemName: "creditcard")
                    .font(.system(size: 10, weight: .regular))
                Text(verbatim: adaBalance?.footerText ?? "ADA  \(adaBalanceStatus ?? "同步中…")")
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.86)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)
        }
        .help(adaBalance?.footerHelp ?? "Ada 余额")
    }

    private var separator: some View {
        Rectangle()
            .fill(Palette.stroke(colorScheme))
            .frame(height: 1)
            .padding(.leading, 30)
    }

    private var cpuRow: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "cpu")
                .font(.system(size: 16.5))
                .frame(width: 22, height: 22)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 1.5) {
                Text("CPU：\(PercentFormat.string(snapshot.cpu.total))")
                    .font(.system(size: 12.5, weight: .semibold))
                metricLine("系统", PercentFormat.string(snapshot.cpu.system))
                metricLine("用户", PercentFormat.string(snapshot.cpu.user))
                metricLine("空闲", PercentFormat.string(snapshot.cpu.idle))
                Sparkline(values: snapshot.cpuHistory)
                    .frame(maxWidth: .infinity)
                    .frame(height: 21)
                    .padding(.top, 3)
            }
        }
        .padding(.vertical, 6)
    }

    private var memoryRow: some View {
        MetricRow(
            icon: "memorychip",
            title: "内存：\(PercentFormat.string(snapshot.memory.usedFraction * 100))",
            lines: [
                ("压力", PercentFormat.string(snapshot.memory.pressureFraction * 100)),
                ("App 内存", ByteFormat.gb(snapshot.memory.app)),
                ("联动内存", ByteFormat.gb(snapshot.memory.wired)),
                ("被压缩", ByteFormat.gb(snapshot.memory.compressed))
            ]
        )
    }

    private var storageRow: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "internaldrive")
                .font(.system(size: 16.5))
                .frame(width: 22, height: 22)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text("储存：\(PercentFormat.string(snapshot.storage.usedFraction * 100)) 已使用")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("\(ByteFormat.gb(snapshot.storage.used)) / \(ByteFormat.gb(snapshot.storage.total))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                UsageBar(fraction: snapshot.storage.usedFraction)
                    .padding(.top, 3)
            }
        }
        .padding(.vertical, 7)
    }

    private var batteryRow: some View {
        var lines: [(String, String)] = []
        if snapshot.battery.isPresent {
            lines.append(("电源", snapshot.battery.powerSource))
            if let health = snapshot.battery.health {
                lines.append(("最大容量", PercentFormat.string(health)))
            }
            if let cycles = snapshot.battery.cycleCount {
                lines.append(("循环计数", "\(cycles)"))
            }
            if let temperature = snapshot.battery.temperatureC {
                lines.append(("温度", String(format: "%.1f°C", temperature)))
            }
        }

        return MetricRow(
            icon: snapshot.battery.iconName,
            title: snapshot.battery.isPresent
                ? "电池：\(PercentFormat.string(snapshot.battery.percentage))"
                : "电池：未检测到",
            lines: lines
        )
    }

    private var networkRow: some View {
        let icon = snapshot.network.displayName.contains("Wi-Fi") ? "wifi" : "network"
        return MetricRow(
            icon: icon,
            title: "网络：\(snapshot.network.displayName.isEmpty ? "未连接" : snapshot.network.displayName)",
            lines: [
                ("本地 IP", snapshot.network.localIP.isEmpty ? "—" : snapshot.network.localIP),
                ("上传", ByteFormat.rate(snapshot.network.uploadPerSecond)),
                ("下载", ByteFormat.rate(snapshot.network.downloadPerSecond))
            ]
        )
    }

    // MARK: - 右侧按钮

    private var actionColumn: some View {
        VStack(spacing: 0) {
            ActionTile(icon: "pawprint.fill", title: "跑者", action: actions.runner)
            Spacer(minLength: 6)
            ActionTile(icon: "cart.fill", title: "商店", action: actions.store)
            Spacer(minLength: 6)
            ActionTile(icon: "square.and.pencil", title: "自制", action: actions.custom)
            Spacer(minLength: 6)
            ActionTile(icon: "waveform.path.ecg", title: "活动监视器", action: actions.activityMonitor)
            Spacer(minLength: 6)
            ActionTile(icon: "gearshape.fill", title: "设置", action: actions.settings)
            Spacer(minLength: 6)
            MoreMenuTile(actions: actions, previewMode: previewMode)
        }
        .frame(maxHeight: .infinity)
    }

    private func metricLine(_ label: String, _ value: String) -> some View {
        HStack(spacing: 0) {
            Text("\(label)：")
                .foregroundStyle(.secondary)
            Text(value)
        }
        .font(.system(size: 11))
        .lineLimit(1)
    }
}

struct MetricRow: View {
    let icon: String
    let title: String
    let lines: [(String, String)]
    var trailing: AnyView?

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 16.5))
                .frame(width: 22, height: 22)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 0) {
                        Text("\(line.0)：")
                            .foregroundStyle(.secondary)
                        Text(line.1)
                    }
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if let trailing {
                trailing
            }
        }
        .padding(.vertical, 8)
    }
}

struct PopoverPreview: View {
    var snapshot: SystemSnapshot = .preview
    var scheme: ColorScheme = .dark

    var body: some View {
        PopoverView(snapshot: snapshot, previewMode: true)
            .environment(\.colorScheme, scheme)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(0)
    }
}
