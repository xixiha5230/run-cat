import AppKit
import SwiftUI

@MainActor
final class WindowManager {
    static let shared = WindowManager()

    private var controllers: [String: NSWindowController] = [:]

    private init() {}

    func show<Content: View>(
        id: String,
        title: String,
        size: NSSize,
        @ViewBuilder content: () -> Content
    ) {
        NSApp.activate(ignoringOtherApps: true)

        if let controller = controllers[id], let window = controller.window {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: content())
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.center()

        let controller = NSWindowController(window: window)
        controllers[id] = controller
        controller.showWindow(nil)
        window.makeKey()
    }

    func closeAll() {
        controllers.values.forEach { $0.close() }
        controllers.removeAll()
    }
}
