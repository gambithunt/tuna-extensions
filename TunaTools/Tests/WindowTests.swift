import AppKit

@MainActor final class TunaToolsWindowTestDelegate: NSObject, NSApplicationDelegate {
    private var step = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await check(title: "ports") { PortsWindow.showFromLauncher() }
            await check(title: "connection") { ConnectionWindow.showFromLauncher() }
            await check(title: "connection") { ConnectionWindow.showFromLauncher(tab: .devices) }
            await check(title: "hogs") { HogsWindow.showFromLauncher() }
            await check(title: "storage") { StorageWindow.showFromLauncher() }
            await check(title: "storage") { StorageWindow.showFromLauncher(.cleanup) }
            await check(title: "media") { MediaWindow.showFromLauncher() }
            await check(title: "video to prompt") { VideoPromptWindow.showFromLauncher() }
            print("Passed window focus, borderless window chrome, Escape dismissal, and reopening checks.")
            NSApp.terminate(nil)
        }
    }

    private func check(title: String, show: @escaping @MainActor () -> Void) async {
        show()
        try? await Task.sleep(for: .milliseconds(650))
        guard let window = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else {
            fatalError("Missing visible \(title) window")
        }
        precondition(window.isKeyWindow, "\(title) window must receive keyboard focus")
        precondition(window.styleMask == [.borderless, .fullSizeContentView, .nonactivatingPanel],
                     "\(title) window must be a borderless nonactivating panel")
        precondition(!window.styleMask.contains(.titled), "\(title) window must not draw a system titlebar")
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            precondition(window.standardWindowButton(button) == nil,
                         "\(title) borderless window must have no standard controls")
        }
        precondition(window.contentLayoutRect.size == window.frame.size,
                     "\(title) borderless content must fill the window frame")
        if let hosting = window.contentViewController {
            precondition(hosting.view.frame.size == window.frame.size,
                         "\(title) hosting view must fill the window bounds")
        }
        postEscape(to: window)
        try? await Task.sleep(for: .milliseconds(300))
        precondition(!window.isVisible, "Escape must dismiss \(title)")
        show()
        try? await Task.sleep(for: .milliseconds(650))
        guard let reopened = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else {
            fatalError("\(title) must reopen after Escape")
        }
        reopened.performClose(nil)
        try? await Task.sleep(for: .milliseconds(100))
    }

    private func postEscape(to window: NSWindow) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        NSApp.postEvent(event, atStart: false)
    }
}

@main struct WindowTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = TunaToolsWindowTestDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
