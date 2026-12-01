import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: SystemMonitor?
    private var statusItemController: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let preferences = Preferences()
        let monitor = SystemMonitor()
        let controller = StatusItemController(monitor: monitor, preferences: preferences)
        self.monitor = monitor
        self.statusItemController = controller
        Diagnostics.installIfRequested(monitor: monitor, controller: controller)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.persistHistory()
    }
}
