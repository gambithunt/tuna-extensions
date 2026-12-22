import AppKit

@MainActor final class PreviewDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = Set(CommandLine.arguments.dropFirst())
        if args.contains("--ports") {
            PortsWindow.showFromLauncher()
        } else if args.contains("--connection") {
            ConnectionWindow.showFromLauncher()
        } else if args.contains("--lan") {
            ConnectionWindow.showFromLauncher(tab: .devices)
        } else if args.contains("--hogs") {
            HogsWindow.showFromLauncher()
        } else if args.contains("--storage") {
            StorageWindow.showFromLauncher()
        } else if args.contains("--cleanup") {
            StorageWindow.showFromLauncher(.cleanup)
        } else if args.contains("--media") {
            MediaWindow.showFromLauncher(path: CommandLine.arguments.last.flatMap { $0.hasPrefix("/") ? $0 : nil })
        } else if args.isEmpty || args.contains("--video-prompt") {
            VideoPromptWindow.showFromLauncher(video: CommandLine.arguments.last.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil })
        } else {
            fputs("Use --ports, --connection, --lan, --hogs, --storage, --cleanup, --media or --video-prompt [/path/to/clip].\n", stderr)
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
