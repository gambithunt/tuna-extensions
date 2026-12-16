import Foundation

@main struct ParserTests {
    static func main() {
        var assertions = 0
        func check(_ truth: Bool, _ name: String) {
            guard truth else { fatalError("FAIL: \(name)") }
            assertions += 1
        }
        let apple = MeasurementParser.apple("Downlink: 473.511 Mbps, Uplink: 377.398 Mbps")
        check(apple.download == 473.511 && apple.upload == 377.398, "Apple concurrent progress")
        let liveDown = MeasurementParser.apple("Downlink: capacity 462.270 Mbps, responsiveness 1121 RPM (257.451 MB, 5 flows) - Uplink: capacity 0.000 Mbps, responsiveness 0 RPM (0 B, 0 flows)")
        check(liveDown.download == 462.270 && liveDown.upload == 0 && liveDown.phase == .download, "Real Apple live download format and inactive uplink")
        let liveUp = MeasurementParser.apple("Downlink: capacity 462.270 Mbps, responsiveness 1121 RPM (257.451 MB, 5 flows) - Uplink: capacity 377.398 Mbps, responsiveness 2209 RPM (280.875 MB, 6 flows)")
        check(liveUp.upload == 377.398 && liveUp.phase == .upload, "Real Apple live upload format")
        check(MeasurementParser.apple("Downlink capacity: 1.25 Gbps").download == 1250, "Gigabit conversion")
        check(MeasurementParser.apple("Uplink capacity: 250 kbps").upload == 0.25, "Kilobit conversion")
        check(MeasurementParser.apple("Idle Latency: 26.294 milliseconds | 2281 RPM").latency == 26.294, "Idle latency excludes RPM")
        check(MeasurementParser.apple("Downlink Responsiveness: High (59.104 milliseconds | 1015 RPM)").responsiveness == 1015, "Loaded responsiveness")
        check(MeasurementParser.apple("Test Endpoint: example.aaplimg.com").endpoint == "example.aaplimg.com", "Apple endpoint")
        let down = MeasurementParser.ookla(#"{"type":"download","download":{"bandwidth":12500000,"progress":0.5}}"#)
        check(down.download == 100 && down.phase == .download && down.progress == 0.325, "Ookla bytes to megabits and progress")
        let result = MeasurementParser.ookla(#"{"type":"result","ping":{"latency":12.4,"jitter":0.3},"download":{"bandwidth":62500000},"upload":{"bandwidth":12500000},"server":{"name":"Test","location":"Cape Town"},"result":{"url":"https://www.speedtest.net/result/c/example"}}"#)
        check(result.download == 500 && result.upload == 100, "Ookla final throughput")
        check(result.latency == 12.4 && result.jitter == 0.3 && result.final, "Ookla final latency")
        check(result.endpoint == "Test · Cape Town", "Ookla server label")
        check(result.resultURL != nil, "Canonical result link")
        check(MeasurementParser.ookla(#"{"type":"result","result":{"url":"javascript:alert(1)"}}"#).resultURL == nil, "Reject unsafe result links")
        check(MeasurementParser.ookla("not json").download == nil, "Malformed stream tolerance")
        check(MeasurementParser.apple("Downlink capacity: nan Mbps").download == nil, "Malformed numbers")
        check(MeasurementParser.ookla(#"{"type":"log","level":"error","message":"Unreachable"}"#).error == "Unreachable", "Engine error propagation")
        print("Passed \(assertions) measurement parser checks.")
    }
}
