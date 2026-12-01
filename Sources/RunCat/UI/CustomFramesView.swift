import SwiftUI

struct CustomFramesView: View {
    @ObservedObject var preferences: Preferences
    @State private var frameCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("自制跑者")
                .font(.system(size: 20, weight: .bold))
            Text("把若干张 PNG / JPG 帧按文件名顺序放进下面的文件夹，RunCat 会循环播放。建议 48×48 左右、透明背景，帧数 4–12 张。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(CustomFrameStore.directory.path)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(0.05))
                )

            HStack(spacing: 10) {
                Button("打开文件夹") {
                    CustomFrameStore.sampleFramesIfNeeded()
                    CustomFrameStore.revealInFinder()
                    reload()
                }
                Button("重新加载") { reload() }
                Spacer()
                Text("已加载 \(frameCount) 帧")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Toggle("在菜单栏使用自制帧", isOn: $preferences.useCustomFrames)
                .disabled(frameCount == 0)

            Text("提示：第一次打开会放入一组示例帧，直接替换成你自己的图片即可。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 540, height: 330, alignment: .topLeading)
        .onAppear(perform: reload)
    }

    private func reload() {
        frameCount = CustomFrameStore.frameURLs().count
        NotificationCenter.default.post(name: .customFramesDidChange, object: nil)
    }
}
