import Foundation

@main struct ModelTests {
    @MainActor static func main() {
        var assertions = 0
        func check(_ truth: Bool, _ name: String) {
            guard truth else { fatalError("FAIL: \(name)") }
            assertions += 1
        }
        let preferences = UserDefaults(suiteName: ProcessInfo.processInfo.environment["SPEEDTEST_DEFAULTS_SUITE"] ?? "com.delon.tuna.speedtest")!
        let saved = preferences.string(forKey: "engine")
        defer {
            if let saved { preferences.set(saved, forKey: "engine") }
            else { preferences.removeObject(forKey: "engine") }
        }
        let model = SpeedTestModel()
        model.engine = .apple
        check(model.engine == .apple && preferences.string(forKey: "engine") == "apple", "Initial Apple selection")
        model.switchEngine()
        check(model.engine == .ookla, "Tab style switch goes from Apple to Ookla")
        check(preferences.string(forKey: "engine") == "ookla", "Ookla switch persists preference")
        check(!model.running && model.phase == .ready, "Idle switch stays ready")
        model.switchEngine()
        check(model.engine == .apple, "Second switch goes from Ookla to Apple")
        check(preferences.string(forKey: "engine") == "apple", "Apple switch persists preference")
        model.loadPreview()
        model.switchEngine()
        check(model.engine == .ookla && model.phase == .ready && !model.hasResults && model.samples.isEmpty, "Switch clears stale results")
        preferences.set("sentinel", forKey: "engine")
        model.selectEngine(.ookla)
        check(model.engine == .ookla, "Selecting current engine is a no-op")
        check(preferences.string(forKey: "engine") == "sentinel", "No-op selection does not persist")
        model.loadPreview()
        model.selectEngine(.ookla)
        check(model.engine == .ookla, "Selecting other engine switches")
        check(preferences.string(forKey: "engine") == "sentinel", "Preview engine selection does not persist preference")
        check(model.phase == .ready && !model.hasResults && model.samples.isEmpty && model.download == nil,
              "Selecting other engine clears stale results")
        print("Passed \(assertions) engine switch checks.")
    }
}
