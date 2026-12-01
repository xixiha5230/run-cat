import AppKit
import SwiftUI

struct CatPreview: View {
    let style: CatStyle
    var interval: TimeInterval = 1.0 / 12.0
    var height: CGFloat = 150

    @State private var frames: [NSImage] = []

    var body: some View {
        // 用 display link 驱动、按当前间隔取模，任何倍率/模式变化都会立即反映到预览。
        TimelineView(.animation) { timeline in
            Group {
                if frames.isEmpty {
                    Color.clear
                } else {
                    let step = max(interval, 0.011)
                    let index = Int(timeline.date.timeIntervalSinceReferenceDate / step) % frames.count
                    Image(nsImage: frames[index])
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .onAppear { reload(for: style) }
        // 用 onChange 回调里的新值刷新，避免闭包捕获到上一帧 View 的旧 style，
        // 造成「点了新跑者却显示上一个跑者」。
        .onChange(of: style) { newStyle in reload(for: newStyle) }
    }

    private func reload(for style: CatStyle) {
        frames = CatRenderer.images(
            style: style,
            height: height,
            frames: 8,
            color: .labelColor,
            template: false
        )
    }
}
