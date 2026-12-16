import AppKit

@MainActor final class WindowTestDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            SpeedTestWindow.show(start: false, preview: true)
            try? await Task.sleep(for: .milliseconds(400))
            guard let window = NSApp.windows.first(where: { $0.title == "speedtest" }) else { fatalError("Missing window") }
            precondition(window.isVisible && window.isKeyWindow, "Panel must receive keyboard focus")
            precondition(window.styleMask == [.borderless, .fullSizeContentView, .nonactivatingPanel],
                         "Window must be a borderless nonactivating panel")
            precondition(!window.styleMask.contains(.titled), "Window must not draw a system titlebar")
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                precondition(window.standardWindowButton(button) == nil, "Borderless window must have no standard controls")
            }
            precondition(window.contentLayoutRect.size == window.frame.size,
                         "Borderless content must fill the window frame")
            if let hosting = window.contentViewController {
                precondition(hosting.view.frame.size == window.frame.size,
                             "Hosting view must fill the window bounds")
            }
            let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            NSApp.postEvent(escape, atStart: false)
            try? await Task.sleep(for: .milliseconds(300))
            precondition(!window.isVisible, "Escape must dismiss the window")
            SpeedTestWindow.show(start: false, preview: true)
            try? await Task.sleep(for: .milliseconds(300))
            guard let reopened = NSApp.windows.first(where: { $0.title == "speedtest" && $0.isVisible }) else { fatalError("Window must reopen after Escape") }
            reopened.performClose(nil)
            print("Passed keyboard focus, borderless window chrome, Escape dismissal and reopening checks.")
            NSApp.terminate(nil)
        }
    }
}

@main struct WindowTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = WindowTestDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
