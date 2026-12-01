import AppKit
import SwiftUI

struct StoreView: View {
    @ObservedObject var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("猫猫商店")
                    .font(.system(size: 24, weight: .bold))
                Text("挑一只陪你写代码的猫，点击即可换上。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                ForEach(CatStyle.allCases) { style in
                    themeCard(style)
                }
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("自制跑者")
                        .font(.system(size: 13, weight: .semibold))
                    Text("把自己画的 PNG 帧放进文件夹，就能在菜单栏里跑起来。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("打开文件夹") {
                    CustomFrameStore.sampleFramesIfNeeded()
                    CustomFrameStore.revealInFinder()
                }
            }
        }
        .padding(24)
        .frame(width: 740, height: 430, alignment: .topLeading)
    }

    private func themeCard(_ style: CatStyle) -> some View {
        let selected = preferences.style == style
        return VStack(spacing: 10) {
            if let image = CatRenderer.images(style: style, height: 96, frames: 8, color: .labelColor, template: false).dropFirst(3).first {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: 96)
            }
            VStack(spacing: 2) {
                Text(style.title).font(.system(size: 13, weight: .semibold))
                Text(style.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button(selected ? "使用中" : "换上这只") {
                preferences.style = style
                preferences.useCustomFrames = false
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(selected)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? Palette.accent.opacity(0.12) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    selected ? Palette.accent.opacity(0.6) : Color.primary.opacity(0.08),
                    lineWidth: selected ? 1.5 : 1
                )
        )
    }
}
