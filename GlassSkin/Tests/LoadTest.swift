import AppKit
import TunaKit

@main struct LoadTest {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let bundle = Bundle(path: CommandLine.arguments[1])!
        try bundle.loadAndReturnError()
        let manifest = try ThemeManifest.load(from: bundle)
        print("manifest:", manifest.identifier, manifest.name, manifest.bundleName, manifest.windowClassName)
        for s in manifest.settings { print("setting:", s.key, s.type, s.defaultValue, s.options.map(\.label)) }
        precondition(manifest.settings.count == 6)
        let name = "\(manifest.bundleName).\(manifest.windowClassName)"
        guard let type = NSClassFromString(name) as? MainWindow.Type else { fatalError("no window class \(name)") }
        let window = type.init(userState: FakeModel())
        window.position(on: NSScreen.main!)
        window.contentView?.layoutSubtreeIfNeeded()
        precondition(window.contentView != nil && window.frame.width == 640, "\(window.frame)")
        print("Passed: theme bundle, settings and window class load with Tuna's TunaKit.", window.frame)
    }
}
