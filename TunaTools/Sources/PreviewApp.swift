import AppKit

@MainActor final class PreviewDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = Set(CommandLine.arguments.dropFirst())
        if args.contains("--ports") {
            PortsWindow.showFromLauncher()
        } else if args.contains("--connection") {
            ConnectionWindow.showFromLauncher()
        } else {
            fputs("Use --ports or --connection.\n", stderr)
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main struct PreviewApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = PreviewDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
