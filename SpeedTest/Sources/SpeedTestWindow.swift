import AppKit
import SwiftUI
import OSLog

// A utility panel can receive keyboard focus even though Tuna is a menu-bar app.
private final class SpeedTestPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // A borderless window has no close button, so performClose() would beep/no-op.
    override func performClose(_ sender: Any?) { close() }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

@MainActor
final class SpeedTestWindow: NSObject, NSWindowDelegate {
    private static let log = Logger(subsystem: "com.delon.tuna.speedtest", category: "window")
    private static var current: SpeedTestWindow?
    let model = SpeedTestModel()
    private let window: NSWindow
    private var escapeMonitor: Any?

    static func showFromLauncher() {
        // Capture the launcher's display before its dismiss policy changes focus.
        let screen = NSApp.keyWindow?.screen ?? NSScreen.screens.first {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        } ?? NSScreen.main
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            show(on: screen)
        }
    }

    static func show(start: Bool = true, preview: Bool = false, on screen: NSScreen? = nil) {
        log.notice("show requested")
        let controller = current ?? SpeedTestWindow()
        current = controller
        if preview {
            if ProcessInfo.processInfo.environment["SPEEDTEST_OOKLA_SIMULATE"] == nil { controller.model.selectEngine(.ookla) }
            controller.model.loadPreview()
        }
        if let screen {
            let area = screen.visibleFrame
            let size = controller.window.frame.size
            controller.window.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
        }
        controller.bringToFront()
        if start && !controller.model.running { controller.model.start() }
        // Match Tuna’s first-party window pattern: recover focus after launcher dismissal.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            if current === controller { controller.bringToFront() }
            log.notice("window visible=\(controller.window.isVisible) occluded=\(!controller.window.occlusionState.contains(.visible)) hidden=\(NSApp.isHidden) active=\(NSApp.isActive) key=\(controller.window.isKeyWindow) activeSpace=\(controller.window.isOnActiveSpace) frame=\(NSStringFromRect(controller.window.frame), privacy: .public)")
        }
    }

    private override init() {
        let panel = SpeedTestPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 720),
                          styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.level = .normal
        window = panel
        super.init()
        window.title = "speedtest"
        GlassChromeWindow.configure(window)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53,
               event.window === self.window || NSApp.keyWindow === self.window {
                self.window.performClose(nil)
                return nil
            }
            if event.keyCode == 48,
               event.modifierFlags.intersection([.shift, .control, .option, .command, .function]).isEmpty,
               event.window === self.window || NSApp.keyWindow === self.window,
               self.window.attachedSheet == nil,
               !(self.window.firstResponder is NSTextView),
               !(self.window.firstResponder is NSTextField) {
                if !event.isARepeat { self.model.switchEngine() }
                return nil
            }
            return event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationWillTerminate),
            name: NSApplication.willTerminateNotification, object: nil)
        if #available(macOS 26.0, *) {
            let hosting = NSHostingController(rootView: SpeedTestView(model: model))
            GlassChromeWindow.size(window, to: hosting)
        } else {
            window.center()
        }
    }

    private func bringToFront() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        window.orderFrontRegardless()
    }

    func windowDidResize(_ notification: Notification) {
        GlassChromeWindow.invalidateShadow(window)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshOoklaStatus()
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        Self.log.notice("window closed; test stopped")
        Self.current = nil
    }

    @objc private func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
