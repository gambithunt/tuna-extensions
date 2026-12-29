import AppKit
import TunaKit

/// Shows the built skin over a sample backdrop, outside Tuna:
///   preview <GlassSkin.framework> [--shots <folder>] [--steps idle,action] [--delay seconds] [--plain] [-CatalogSetting.<id>.<Key> value]
@main struct Preview {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments
        func value(_ name: String) -> String? { args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        let bundle = Bundle(path: args[1])!
        try bundle.loadAndReturnError()
        let manifest = try ThemeManifest.load(from: bundle)
        let type = NSClassFromString("\(manifest.bundleName).\(manifest.windowClassName)") as! MainWindow.Type
        let model = FakeModel()
        let window = type.init(userState: model)
        let screen = NSScreen.main!
        window.position(on: screen)

        let backdrop = NSWindow(contentRect: window.frame.insetBy(dx: -4, dy: -4), styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.level = .screenSaver
        let view = NSView(frame: NSRect(origin: .zero, size: backdrop.frame.size))
        let colours = CAGradientLayer()
        colours.colors = [NSColor(red: 0.08, green: 0.1, blue: 0.2, alpha: 1), NSColor(red: 0.35, green: 0.3, blue: 0.42, alpha: 1), NSColor(red: 0.75, green: 0.55, blue: 0.45, alpha: 1)].map(\.cgColor)
        view.layer = colours
        view.wantsLayer = true
        let text = NSTextField(wrappingLabelWithString: (0..<34).map { "Sample text behind the glass, line \($0), to test how readable it is" }.joined(separator: "\n"))
        text.textColor = .white.withAlphaComponent(0.6)
        text.frame = view.bounds.insetBy(dx: 12, dy: 8)
        if !args.contains("--plain") { view.addSubview(text) }
        backdrop.contentView = view
        backdrop.orderFrontRegardless()
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        window.orderFrontRegardless()

        let steps = value("--steps")?.split(separator: ",").map { FakeModel.Step(rawValue: String($0))! } ?? FakeModel.Step.allCases
        let delay = value("--delay").flatMap(Double.init) ?? 1.2
        let folder = value("--shots")
        let height = NSScreen.screens[0].frame.height
        let f = window.frame
        _ = Task { @MainActor in
            for step in steps {
                model.show(step)
                try await Task.sleep(for: .seconds(delay))
                guard let folder else { continue }
                let shot = Process()
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-R\(Int(f.minX)),\(Int(height - f.maxY)),\(Int(f.width)),\(Int(f.height))", "\(folder)/\(step.rawValue).png"]
                try shot.run()
                while shot.isRunning { try await Task.sleep(for: .milliseconds(20)) }
            }
            app.terminate(nil)
        }
        app.run()
    }
}
