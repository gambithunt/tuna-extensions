import Foundation

// Opt-in integration check: transfers real network data through Apple's engine.
@main struct LiveEngineTests {
    @MainActor static func main() async {
        let model = SpeedTestModel()
        model.engine = .apple
        model.start()
        try? await Task.sleep(for: .milliseconds(300))
        precondition(model.running, "Apple process should launch")
        model.stop()
        precondition(!model.running && model.phase == .cancelled, "Stop should cancel")
        model.start()
        var sawLiveDownload = false
        var sawLiveUpload = false
        while model.running {
            try? await Task.sleep(for: .milliseconds(500))
            if model.running && model.phase == .download && (model.download ?? 0) > 0 { sawLiveDownload = true }
            if model.running && model.phase == .upload && (model.upload ?? 0) > 0 { sawLiveUpload = true }
        }
        print(model.diagnostics)
        precondition(model.hasResults, model.errorMessage ?? "No complete result")
        precondition(sawLiveDownload && sawLiveUpload, "Both phases should stream before completion")
        precondition(model.latency != nil, "Final idle latency should parse")
        precondition(model.samples.contains { $0.direction == "Download" } && model.samples.contains { $0.direction == "Upload" }, "Both graph series should have samples")
        print("Passed live Apple test, cancellation and immediate restart.")
        print("Download: \(model.download!) Mbps; upload: \(model.upload!) Mbps; latency: \(model.latency!) ms; samples: \(model.samples.count)")
    }
}
