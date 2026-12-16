import Foundation

enum TestEngine: String, CaseIterable, Identifiable {
    case apple, ookla
    var id: String { rawValue }
    var title: String { self == .apple ? "Apple Network Quality" : "Ookla Speedtest" }
    var shortTitle: String { self == .apple ? "Apple" : "Ookla" }
}

enum TestPhase: String {
    case ready = "Ready", connecting = "Connecting", latency = "Measuring latency"
    case download = "Testing download", upload = "Testing upload"
    case complete = "Test complete", cancelled = "Test stopped", failed = "Test couldn’t finish"
}

struct MeasurementUpdate {
    var phase: TestPhase?
    var download: Double?
    var upload: Double?
    var latency: Double?
    var jitter: Double?
    var responsiveness: Double?
    var progress: Double?
    var endpoint: String?
    var interface: String?
    var resultURL: URL?
    var error: String?
    var final = false
}

enum MeasurementParser {
    static func apple(_ raw: String) -> MeasurementUpdate {
        let line = raw.replacingOccurrences(of: "\u{001B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        var update = MeasurementUpdate()
        // Both terminal progress and the final verbose summary use these labels.
        update.download = speed(line, label: "Downlink(?: capacity)?")
        update.upload = speed(line, label: "Uplink(?: capacity)?")
        if let upload = update.upload, upload > 0 { update.phase = .upload }
        else if update.download != nil { update.phase = .download }
        if let n = capture(line, "Idle Latency:\\s*([0-9.]+)\\s*milliseconds") {
            update.latency = n
        }
        if let n = capture(line, "(?:Downlink|Uplink) Responsiveness:.*?([0-9.]+)\\s*RPM") {
            update.responsiveness = n
        }
        if let range = line.range(of: "Test Endpoint: ") { update.endpoint = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces) }
        if let range = line.range(of: "Interface: ") { update.interface = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces) }
        if line.localizedCaseInsensitiveContains("error") || line.contains("Failed") {
            update.error = String(line.prefix(400))
        }
        return update
    }

    static func ookla(_ line: String) -> MeasurementUpdate {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return MeasurementUpdate() }
        var u = MeasurementUpdate()
        let download = json["download"] as? [String: Any] ?? [:]
        let upload = json["upload"] as? [String: Any] ?? [:]
        let ping = json["ping"] as? [String: Any] ?? [:]
        func number(_ d: [String: Any], _ key: String) -> Double? { (d[key] as? NSNumber)?.doubleValue }
        // Ookla bandwidth is bytes/second; Apple's is displayed in bits/second.
        if let n = number(download, "bandwidth"), n.isFinite, n >= 0 { u.download = n * 8 / 1_000_000 }
        if let n = number(upload, "bandwidth"), n.isFinite, n >= 0 { u.upload = n * 8 / 1_000_000 }
        u.latency = number(ping, "latency")
        u.jitter = number(ping, "jitter")
        let server = json["server"] as? [String: Any]
        if let name = server?["name"] as? String {
            u.endpoint = [name, server?["location"] as? String].compactMap { $0 }.joined(separator: " · ")
        }
        u.interface = (json["interface"] as? [String: Any])?["name"] as? String
        switch type {
        case "ping": u.phase = .latency; u.progress = number(ping, "progress").map { $0 * 0.1 }
        case "download": u.phase = .download; u.progress = number(download, "progress").map { 0.1 + $0 * 0.45 }
        case "upload": u.phase = .upload; u.progress = number(upload, "progress").map { 0.55 + $0 * 0.45 }
        case "result":
            u.final = true; u.progress = 1
            if let url = (json["result"] as? [String: Any])?["url"] as? String,
               let parsed = URL(string: url), parsed.scheme == "https", parsed.host == "www.speedtest.net" {
                u.resultURL = parsed
            }
        case "log":
            if (json["level"] as? String) == "error" { u.error = json["message"] as? String }
        default: break
        }
        return u
    }

    private static func speed(_ line: String, label: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: label + ":\\s*(?:capacity\\s+)?([0-9.]+)\\s*([kMGT]?)bps", options: .caseInsensitive),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let nr = Range(m.range(at: 1), in: line), let n = Double(line[nr]), n.isFinite,
              let ur = Range(m.range(at: 2), in: line) else { return nil }
        let scale: Double = switch line[ur].uppercased() {
        case "K": 0.001; case "M": 1; case "G": 1000; case "T": 1_000_000; default: 0.000001
        }
        return max(0, n * scale)
    }

    private static func capture(_ line: String, _ pattern: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let r = Range(m.range(at: 1), in: line), let n = Double(line[r]), n.isFinite else { return nil }
        return n
    }
}
