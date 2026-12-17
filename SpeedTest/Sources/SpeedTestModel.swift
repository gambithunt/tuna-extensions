import AppKit
import Observation
import Darwin

struct SpeedSample: Identifiable {
    let id = UUID()
    let time: Double
    let mbps: Double
    let direction: String
}

@MainActor @Observable
final class SpeedTestModel {
    var engine: TestEngine = .apple {
        didSet { if !running { clear(); if !preview { preferences.set(engine.rawValue, forKey: "engine") } } }
    }
    private(set) var phase: TestPhase = .ready
    private(set) var download: Double?
    private(set) var upload: Double?
    private(set) var latency: Double?
    private(set) var jitter: Double?
    private(set) var responsiveness: Double?
    private(set) var progress: Double?
    private(set) var endpoint = "Automatic server selection"
    private(set) var interface = "Default network interface"
    private(set) var resultURL: URL?
    private(set) var samples: [SpeedSample] = []
    private(set) var errorMessage: String?
    private(set) var elapsed = 0.0
    private(set) var copied = false
    private(set) var running = false
    private(set) var preview = false
    private(set) var diagnostics = ""
    private(set) var ooklaStatus: OoklaSetupStatus = .missing(hasBrew: false, conflict: false)
    private(set) var needsTerms = false
    @ObservationIgnored private let preferences = UserDefaults(suiteName: ProcessInfo.processInfo.environment["SPEEDTEST_DEFAULTS_SUITE"] ?? "com.delon.tuna.speedtest")!
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored private var began = Date()
    @ObservationIgnored private var receivedFinal = false
    @ObservationIgnored private var pendingOoklaStart = false
    @ObservationIgnored private var ooklaCheckID = UUID()

    init() {
        if let saved = preferences.string(forKey: "engine"), let e = TestEngine(rawValue: saved) { engine = e }
        ooklaStatus = .checking
        if let savedPath = preferences.string(forKey: "ooklaVerifiedPath"), FileManager.default.isExecutableFile(atPath: savedPath) {
            ooklaStatus = .ready(path: savedPath)
        }
        refreshOoklaStatus()
    }

    var activeSpeed: Double? { phase == .upload ? upload : download }
    var hasResults: Bool { phase == .complete }
    var graphMaximum: Double { max(100, (samples.map(\.mbps).max() ?? 0) * 1.15) }
    var ooklaPath: String? {
        if case let .ready(path) = ooklaStatus { return path }
        return nil
    }
    var officialOoklaPath: String? {
        switch ooklaStatus {
        case let .ready(path), let .needsTerms(path): return path
        default: return nil
        }
    }

    var shouldShowOoklaSetup: Bool { engine == .ookla && !running && ooklaStatus != .checking && (ooklaPath == nil || needsTerms) }
    var ooklaHasBrew: Bool { if case let .missing(hasBrew, _) = ooklaStatus { return hasBrew }; if case let .deprecatedOnly(_, hasBrew) = ooklaStatus { return hasBrew }; return false }
    var ooklaHasConflict: Bool { if case let .missing(_, conflict) = ooklaStatus { return conflict }; return false }
    var ooklaRemoveDeprecated: Bool { if case .deprecatedOnly = ooklaStatus { return true }; return ooklaHasConflict }

    func refreshOoklaStatus() {
        let checkID = UUID(); ooklaCheckID = checkID
        let simulation = ProcessInfo.processInfo.environment["SPEEDTEST_OOKLA_SIMULATE"]
        if preview, let simulation {
            switch simulation {
            case "missing": ooklaStatus = .missing(hasBrew: true, conflict: false)
            case "nobrew": ooklaStatus = .missing(hasBrew: false, conflict: false)
            case "deprecated": ooklaStatus = .deprecatedOnly(path: "/opt/homebrew/bin/speedtest", hasBrew: true)
            case "terms": ooklaStatus = .needsTerms(path: "/opt/homebrew/bin/speedtest")
            case "ready": ooklaStatus = .ready(path: "/opt/homebrew/bin/speedtest")
            default: break
            }
            if case .needsTerms = ooklaStatus { needsTerms = true } else { needsTerms = false }
            return
        }
        let hasProvisionalPath: Bool
        if case .ready = ooklaStatus { hasProvisionalPath = true } else { hasProvisionalPath = false }
        if !hasProvisionalPath { ooklaStatus = .checking }
        let paths = [preferences.string(forKey: "ooklaPath"), "/opt/homebrew/bin/speedtest", "/usr/local/bin/speedtest"].compactMap { $0 }
        let deprecatedPaths = ["/opt/homebrew/bin/speedtest-cli", "/usr/local/bin/speedtest-cli"]
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.isExecutableFile(atPath: $0) }
        let termsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.ookla.speedtest-cli/speedtest-cli.json")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let candidates = paths.map { path in OoklaCandidate(path: path, isExecutable: FileManager.default.isExecutableFile(atPath: path), versionOutput: Self.versionOutput(path: path)) }
            let status = resolveOoklaStatus(candidates: candidates, brewPresent: brew,
                deprecatedSpeedtestCLI: deprecatedPaths.contains { FileManager.default.isExecutableFile(atPath: $0) },
                termsAccepted: ooklaTermsAccepted(at: termsURL))
            DispatchQueue.main.async {
                guard let self, self.ooklaCheckID == checkID else { return }
                self.ooklaStatus = status
                if case .needsTerms = status { self.needsTerms = true } else { self.needsTerms = false }
                if case let .ready(path) = status { self.preferences.set(path, forKey: "ooklaVerifiedPath") }
                if self.pendingOoklaStart {
                    self.pendingOoklaStart = false
                    if case .ready = status { self.start() } else { self.errorMessage = "Set up the official Ookla Speedtest CLI first." }
                }
            }
        }
    }

    nonisolated private static func versionOutput(path: String) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process(); let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path); process.arguments = ["--version"]
        process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate(); return nil }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
    }

    func selectOokla() {
        let panel = NSOpenPanel()
        panel.title = "Choose the official Ookla speedtest executable"
        panel.message = "Install Ookla Speedtest CLI and run it once in Terminal to review its terms. Select the speedtest executable here."
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        if panel.runModal() == .OK, let url = panel.url, FileManager.default.isExecutableFile(atPath: url.path) {
            preferences.set(url.path, forKey: "ooklaPath")
            refreshOoklaStatus()
            // Trigger observation after saving the non-observed preference.
            errorMessage = nil
            endpoint = "Ookla executable selected"
        }
    }

    func start() {
        guard !running else { return }
        if engine == .ookla, ooklaStatus == .checking {
            pendingOoklaStart = true
            return
        }
        clear()
        preview = false
        guard engine != .ookla || ooklaPath != nil else {
            errorMessage = "Set up the official Ookla Speedtest CLI first."
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: engine == .apple ? "/usr/bin/networkQuality" : ooklaPath!)
        p.arguments = engine == .apple ? ["-s", "-v", "-M", "60"] : ["--format=json", "--progress=yes", "--progress-update-interval=250"]
        p.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C", "LANG": "en_US.UTF-8", "TERM": "dumb"]) { _, new in new }
        // EOF on stdin prevents unseen interactive prompts. Never auto-accept Ookla terms.
        p.standardInput = FileHandle.nullDevice
        var master: Int32 = -1
        var slave: Int32 = -1
        // networkQuality truncates its live line to the terminal width. Give both
        // measurements room even when no visible terminal is attached.
        var size = winsize(ws_row: 24, ws_col: 512, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else {
            phase = .failed; errorMessage = "Couldn’t create the test’s output connection."; return
        }
        let output = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        p.standardOutput = output
        p.standardError = output
        do { try p.run() }
        catch {
            Darwin.close(master); Darwin.close(slave)
            phase = .failed; errorMessage = error.localizedDescription; return
        }
        Darwin.close(slave)
        process = p
        running = true
        phase = .connecting
        began = Date()
        let id = UUID(); runID = id
        let selectedEngine = engine
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, running, runID == id else { return }
                elapsed = Date().timeIntervalSince(began)
                if elapsed > 150 { stop(timedOut: true); return }
            }
        }
        let descriptor = master
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { Darwin.close(descriptor) }
            var buffer = [UInt8](repeating: 0, count: 8192)
            var pending = Data()
            while true {
                let count = Darwin.read(descriptor, &buffer, buffer.count)
                if count <= 0 { if count < 0 && errno == EINTR { continue }; break }
                pending.append(contentsOf: buffer.prefix(count))
                var lines: [String] = []
                while let index = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                    if index > pending.startIndex { lines.append(String(decoding: pending[..<index], as: UTF8.self)) }
                    pending.removeSubrange(...index)
                }
                if pending.count > 65536 { pending.removeAll() }
                let batch = lines
                DispatchQueue.main.async { [weak self] in self?.consume(batch, engine: selectedEngine, id: id) }
            }
            if !pending.isEmpty {
                let tail = String(decoding: pending, as: UTF8.self)
                DispatchQueue.main.async { [weak self] in self?.consume([tail], engine: selectedEngine, id: id) }
            }
            p.waitUntilExit()
            let status = p.terminationStatus
            DispatchQueue.main.async { [weak self] in self?.finish(status: status, id: id) }
        }
    }

    private func consume(_ lines: [String], engine: TestEngine, id: UUID) {
        guard running, id == runID else { return }
        for line in lines {
            diagnostics = String((diagnostics + line + "\n").suffix(16000))
            let u = engine == .apple ? MeasurementParser.apple(line) : MeasurementParser.ookla(line)
            if let value = u.phase { phase = value }
            if let value = u.download, value.isFinite {
                download = value
                if u.phase != .upload { append(value, direction: "Download") }
            }
            if let value = u.upload, value.isFinite {
                upload = value
                if u.phase == .upload { append(value, direction: "Upload") }
            }
            if let value = u.latency, value.isFinite { latency = value }
            if let value = u.jitter, value.isFinite { jitter = value }
            if let value = u.responsiveness, value.isFinite { responsiveness = value }
            if let value = u.progress, value.isFinite { progress = min(1, max(0, value)) }
            if let value = u.endpoint { endpoint = value }
            if let value = u.interface, !value.isEmpty { interface = value }
            if let value = u.resultURL { resultURL = value }
            if let value = u.error { errorMessage = value }
            if u.final { receivedFinal = true }
        }
    }

    private func append(_ value: Double, direction: String) {
        let now = Date().timeIntervalSince(began)
        if let last = samples.last, last.direction == direction, now - last.time < 0.12 { return }
        samples.append(SpeedSample(time: now, mbps: value, direction: direction))
        if samples.count > 1400 { samples.removeFirst(samples.count - 1400) }
    }

    private func finish(status: Int32, id: UUID) {
        guard id == runID, running else { return }
        timer?.cancel(); timer = nil; process = nil; running = false
        elapsed = Date().timeIntervalSince(began)
        if status == 0, download != nil, upload != nil, engine == .apple || receivedFinal {
            phase = .complete; progress = 1; errorMessage = nil
        } else {
            phase = .failed
            if errorMessage == nil {
                let terms = diagnostics.localizedCaseInsensitiveContains("license") || diagnostics.localizedCaseInsensitiveContains("gdpr")
                needsTerms = terms
                if terms { refreshOoklaStatus() }
                errorMessage = terms ? "Run speedtest once in Terminal to review Ookla’s terms, then try again here." : "The engine exited without a complete result (status \(status)). Check the diagnostic output for details."
            }
        }
    }

    func selectEngine(_ e: TestEngine) {
        guard e != engine else { return }
        let wasRunning = running
        if wasRunning { stop() }
        engine = e
        if e == .ookla { refreshOoklaStatus() }
        clear()
        if !preview { preferences.set(engine.rawValue, forKey: "engine") }
        if wasRunning { start() }
    }

    func switchEngine() {
        selectEngine(engine == .apple ? .ookla : .apple)
    }

    func stop(timedOut: Bool = false) {
        guard running else { return }
        let child = process
        child?.terminate()
        // Escalate only this still-running Process; never kill by name or a reused PID.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if let child, child.isRunning { Darwin.kill(child.processIdentifier, SIGKILL) }
        }
        runID = UUID(); timer?.cancel(); timer = nil; process = nil; running = false
        phase = timedOut ? .failed : .cancelled
        if timedOut { errorMessage = "The test took too long. Check your connection and try again." }
    }

    private func clear() {
        phase = .ready; download = nil; upload = nil; latency = nil; jitter = nil
        responsiveness = nil; progress = nil; samples = []; resultURL = nil
        errorMessage = nil; diagnostics = ""; elapsed = 0; copied = false; receivedFinal = false
        endpoint = "Automatic server selection"; interface = "Default network interface"
    }

    func copyResults() {
        guard hasResults else { return }
        var lines = ["speedtest · \(engine.title)", "Download: \(download?.formatted(.number.precision(.fractionLength(1))) ?? "—") Mbps", "Upload: \(upload?.formatted(.number.precision(.fractionLength(1))) ?? "—") Mbps"]
        if preview { lines.insert("Design preview · sample data", at: 0) }
        if let latency { lines.append("Idle latency: \(latency.formatted(.number.precision(.fractionLength(1)))) ms") }
        if let jitter { lines.append("Jitter: \(jitter.formatted(.number.precision(.fractionLength(1)))) ms") }
        if let responsiveness { lines.append("Responsiveness: \(Int(responsiveness)) RPM") }
        lines.append(endpoint)
        if let resultURL { lines.append(resultURL.absoluteString) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        copied = true
    }

    func loadPreview() {
        clear(); preview = true
        if ProcessInfo.processInfo.environment["SPEEDTEST_OOKLA_SIMULATE"] != nil { engine = .ookla; refreshOoklaStatus(); return }
        engine = .apple
        phase = .complete
        download = 473.5; upload = 377.4; latency = 26.3; responsiveness = 1015
        endpoint = "Design preview · sample data"; interface = "Sample connection"; elapsed = 24.2
        samples = (0..<100).map { i in
            let x = Double(i)
            let upload = i >= 55
            let local = upload ? x - 55 : x
            let value = (upload ? 377.4 : 473.5) * (1 - exp(-local / 4)) + sin(x * 0.8) * 9
            return SpeedSample(time: x / 4, mbps: max(0, value), direction: upload ? "Upload" : "Download")
        }
    }
}
