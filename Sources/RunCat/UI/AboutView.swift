import AppKit
import SwiftUI

struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            if let icon = CatRenderer.images(
                style: .classic,
                height: 110,
                frames: 8,
                color: .labelColor,
                template: false
            ).dropFirst(4).first {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: 110)
            }

            Text("RunCat")
                .font(.system(size: 22, weight: .bold))
            Text("版本 \(Bundle.main.appVersion)（\(Bundle.main.buildNumber)）")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Text("菜单栏里的一只跑步猫。CPU 越忙，它跑得越快。\n点击猫猫可以查看 CPU、内存、储存、电池和网络状态。")
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .padding(.horizontal, 40)

            Text("使用 SwiftUI + AppKit 实现，猫猫与图标均为代码绘制。\n灵感来自 Takuto Nakamura 的 RunCat。")
                .font(.system(size: 10.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 460, height: 400)
    }
}

extension Bundle {
    var appVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var buildNumber: String {
        infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
}
