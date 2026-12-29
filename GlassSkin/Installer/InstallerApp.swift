import AppKit

/// Copies the bundled skin into Tuna's folder and offers to restart Tuna. Nothing else.
@main @MainActor struct InstallerApp {
    static let tunaID = "com.brnbw.Tuna"
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Tuna/ExtensionsDev")
    static var target: URL { folder.appending(path: "GlassSkin.framework") }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }

    // NSApplication holds its delegate weakly, so keep it alive here.
    private static let delegate = Delegate()
    /// Windows shown before launch finishes may never appear, so wait for it.
    final class Delegate: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                InstallerApp.run()
                NSApp.terminate(nil)
            }
        }
    }

    static func run() {
        guard let tuna = NSWorkspace.shared.urlForApplication(withBundleIdentifier: tunaID) else {
            ask("Tuna isn't installed", "Get Tuna from tunaformac.com, then open this installer again.", ["OK"])
            return
        }
        let installed = FileManager.default.fileExists(atPath: target.path)
        let choice = ask(installed ? "Update the Liquid Glass skin?" : "Install the Liquid Glass skin?",
                         "It goes in Tuna's extensions folder in your Library. You need Tuna Pro to use it.",
                         [installed ? "Update" : "Install", "Cancel"] + (installed ? ["Remove"] : []))
        if choice == 1 { return }
        do {
            if choice == 2 { try remove() } else { try install() }
        } catch {
            ask("That didn't work", error.localizedDescription, ["OK"])
            return
        }
        let next = choice == 2 ? "Restart Tuna to finish." : "Restart Tuna, then choose Liquid Glass in its theme settings. If Tuna asks whether to trust the extension, approve it."
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: tunaID)
        if ask(choice == 2 ? "Skin removed" : "Skin installed", next, running.isEmpty ? ["Open Tuna", "Later"] : ["Restart Tuna", "Later"]) == 0 {
            restart(running, tuna)
        }
    }

    static func install() throws {
        guard let source = Bundle.main.privateFrameworksURL?.appending(path: "GlassSkin.framework") else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // Copy next to the target first, so a failed copy never leaves a broken skin behind.
        let fresh = folder.appending(path: ".GlassSkin-\(UUID().uuidString)")
        defer { try? files.removeItem(at: fresh) }
        try files.copyItem(at: source, to: fresh)
        try remove()
        try files.moveItem(at: fresh, to: target)
    }

    static func remove() throws {
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
    }

    static func restart(_ running: [NSRunningApplication], _ tuna: URL) {
        running.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(10)
        while running.contains(where: { !$0.isTerminated }), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        var done = false
        var failed = running.contains { !$0.isTerminated }
        if !failed {
            NSWorkspace.shared.openApplication(at: tuna, configuration: .init()) { _, error in
                let problem = error != nil
                DispatchQueue.main.async { failed = problem; done = true }
            }
            while !done, Date() < deadline.addingTimeInterval(10) { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        }
        if failed || !done { ask("Tuna didn't restart", "The skin is in place. Quit and reopen Tuna yourself.", ["OK"]) }
    }

    @discardableResult static func ask(_ title: String, _ text: String, _ buttons: [String]) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
