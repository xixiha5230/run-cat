import AppKit
import SwiftUI

/// 跑者窗口里的大预览也交给 Core Animation 播放。
/// 这样 SwiftUI 不需要按帧刷新，窗口关闭后隐藏的预览也不会留下计时器空转。
struct CatPreview: NSViewRepresentable {
    let style: CatStyle
    var interval: TimeInterval = 1.0 / 12.0
    var height: CGFloat = 150

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> RunnerAnimationView {
        let view = RunnerAnimationView(frame: .zero)
        reload(view, coordinator: context.coordinator)
        view.setInterval(interval)
        return view
    }

    func updateNSView(_ view: RunnerAnimationView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.style != style || coordinator.height != height {
            reload(view, coordinator: coordinator)
        }
        view.setInterval(interval)
    }

    private func reload(_ view: RunnerAnimationView, coordinator: Coordinator) {
        let frames = CatRenderer.images(
            style: style,
            height: height,
            frames: 8,
            color: .black,
            template: true,
            pixelScale: 2
        )
        view.setFrames(frames)
        coordinator.style = style
        coordinator.height = height
    }

    final class Coordinator {
        var style: CatStyle?
        var height: CGFloat?
    }
}
