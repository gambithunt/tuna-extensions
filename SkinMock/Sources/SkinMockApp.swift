import AppKit
import SwiftUI

final class MockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    let state: MockState
    init(state: MockState) {
        self.state = state
        super.init(contentRect: NSRect(x: 0, y: 0, width: 510, height: 670), styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: MockView(state: state))
        center()
    }
    override func keyDown(with event: NSEvent) { state.key(event) }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: MockPanel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = MockState()
        let panel = MockPanel(state: state)
        self.panel = panel
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        pressTestKeys(in: panel)
    }

    /// Test aid: --keys 48,125 sends those key codes through the window, one a second, after two seconds.
    private func pressTestKeys(in panel: MockPanel) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "--keys"), arguments.indices.contains(i + 1) else { return }
        for (n, code) in arguments[i + 1].split(separator: ",").compactMap({ UInt16($0) }).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(n)) {
                let digits: [UInt16: String] = [18: "1", 19: "2", 20: "3", 21: "4"]
                let text = digits[code] ?? ""
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
                NSApp.sendEvent(event)
            }
        }
    }
}

@main @MainActor struct SkinMockApp {
    // NSApplication holds its delegate weakly, so keep it alive here.
    private static let delegate = AppDelegate()
    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}
