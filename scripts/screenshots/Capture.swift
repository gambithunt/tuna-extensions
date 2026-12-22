import AppKit
import SwiftUI

/// Photographs a window over an opaque backdrop, so nothing from the real desktop shows through the glass.
@MainActor enum Capture {
    static let folder = URL(fileURLWithPath: CommandLine.arguments[1])

    static func run(_ shots: @escaping @MainActor () async -> Void) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["APPEARANCE"] == "light" ? .aqua : .darkAqua)
        Task { await shots(); exit(0) }
        app.run()
    }

    static func shoot(_ window: NSWindow, _ name: String) async {
        let screen = NSScreen.screens[0], margin: CGFloat = 40
        let area = window.frame.size
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - area.width / 2, y: screen.visibleFrame.midY - area.height / 2))
        let region = window.frame.insetBy(dx: -margin, dy: -margin)
        let backdrop = NSWindow(contentRect: region.insetBy(dx: -80, dy: -80), styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.contentView = NSHostingView(rootView: Backdrop())
        backdrop.level = .screenSaver  // above notifications and the app switcher
        window.level = .screenSaver
        backdrop.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(900))
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let top = screen.frame.maxY - region.maxY
        task.arguments = ["-x", "-R\(Int(region.minX)),\(Int(top)),\(Int(region.width)),\(Int(region.height))", folder.appendingPathComponent(name + ".png").path]
        do { try task.run(); task.waitUntilExit() } catch { fatalError("screencapture: \(error)") }
        guard task.terminationStatus == 0 else { fatalError("screencapture failed. Allow Screen Recording for your terminal.") }
        window.orderOut(nil)
        backdrop.orderOut(nil)
    }
}

/// The README gradient, or with BACKDROP=page a white page of text, which is the hardest case for the glass.
private struct Backdrop: View {
    var body: some View {
        if ProcessInfo.processInfo.environment["BACKDROP"] == "page" {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<40, id: \.self) { row in
                    Text(String(repeating: "Sample page text \(row)   ", count: 12)).font(.system(size: 15, weight: row % 4 == 0 ? .bold : .regular)).lineLimit(1).fixedSize()
                    Divider()
                }
            }.foregroundStyle(.black).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(.white).clipped().environment(\.colorScheme, .light)
        } else {
            LinearGradient(colors: [Color(red: 0.10, green: 0.22, blue: 0.36), Color(red: 0.24, green: 0.16, blue: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}
