import AppKit

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

var applicationDelegate: AppDelegate?

MainActor.assumeIsolated {
    if let exitCode = PetHookCLI.runFromCommandLine() {
        exit(exitCode)
    }
    if let exitCode = PreviewRenderer.runFromCommandLine() {
        exit(exitCode)
    }
    if let exitCode = PetSkinCLI.runFromCommandLine() {
        exit(exitCode)
    }
    applicationDelegate = AppDelegate()
    application.delegate = applicationDelegate
    application.run()
}
