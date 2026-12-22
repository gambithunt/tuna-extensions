import AppKit

@main struct Screenshots {
    @MainActor static func main() {
        Capture.run {
            SpeedTestWindow.show(start: false, preview: true)
            try? await Task.sleep(for: .milliseconds(500))
            guard let window = NSApp.windows.first(where: { $0.title == "speedtest" }) else { fatalError("No speedtest window") }
            await Capture.shoot(window, "speedtest")
        }
    }
}
