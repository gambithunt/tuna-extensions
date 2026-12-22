import AppKit
import SwiftUI
import Observation
import Foundation
import Darwin
import OSLog
import Network

// MARK: - Pure parsing and bounded system helpers

public enum ConnectionCheck: String, CaseIterable, Sendable {
    case interface = "Interface"
    case publicIP = "Public IP"
    case route = "Default route"
    case dns = "System DNS"
    case gateway = "Gateway ping"
    case internet = "Internet ping"
}

public enum ConnectionCheckStatus: Sendable, Equatable {
    case idle, running, success, failure
}

public struct ConnectionCheckResult: Sendable, Equatable {
    public var status: ConnectionCheckStatus
    public var detail: String
    public var timestamp: Date?
    public init(status: ConnectionCheckStatus = .idle, detail: String = "", timestamp: Date? = nil) { self.status = status; self.detail = detail; self.timestamp = timestamp }
}

public struct ConnectionAddress: Sendable, Equatable {
    public let address: String
    public let interface: String
    public let isIPv6: Bool
}

public struct ConnectionInterfaceInfo: Sendable, Equatable {
    public let name: String
    public let addresses: [ConnectionAddress]
}

public struct ConnectionRouteInfo: Sendable, Equatable {
    public let gateway: String?
    public let interface: String?
}

public enum ConnectionDiagnostics {
    public static func isIPAddress(_ value: String) -> Bool {
        var v4 = in_addr(); var v6 = in6_addr()
        return value.withCString { inet_pton(AF_INET, $0, &v4) == 1 } || value.withCString { inet_pton(AF_INET6, $0, &v6) == 1 }
    }

    public static func parseRoute(_ text: String) -> ConnectionRouteInfo {
        var gateway: String?; var iface: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let p = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard p.count >= 2 else { continue }
            let key = p[0].lowercased()
            if key == "gateway:" { gateway = String(p[1]) }
            if key == "interface:" { iface = String(p[1]) }
        }
        return ConnectionRouteInfo(gateway: gateway, interface: iface)
    }

    public static func parsePing(_ text: String) -> (sent: Int, received: Int, averageMS: Double?) {
        var sent = 0; var received = 0; var average: Double?
        for line in text.split(whereSeparator: \.isNewline) {
            let s = String(line)
            if s.contains("packets transmitted") {
                let nums = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if nums.count >= 2 { sent = nums[0]; received = nums[1] }
            }
            if let range = s.range(of: " = "), let ms = s[range.upperBound...].split(separator: " ").first {
                let parts = ms.split(separator: "/").compactMap { Double($0) }
                if parts.count >= 2 { average = parts[1] }
            }
        }
        return (sent, received, average)
    }

    public static func parseDNS(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard lower.contains("status: noerror") else { return false }
        if lower.contains("has address") || lower.contains("internet address") { return true }
        guard let section = lower.range(of: "answer section:") else { return false }
        let tail = String(lower[section.upperBound...])
        let lines = tail.split(whereSeparator: { character in character == "\n" || character == "\r" })
        return lines.contains { line in
            let value = line.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !value.hasPrefix(";") else { return false }
            let fields = value.split(whereSeparator: { $0 == " " || $0 == "\t" })
            return fields.count >= 5 && ["a", "aaaa", "cname", "mx", "txt"].contains(String(fields[3]).lowercased())
        }
    }

    public static func formatLoss(sent: Int, received: Int) -> String {
        guard sent > 0 else { return "No packets sent" }
        return "\(received)/\(sent) received (\(Int((1 - Double(received) / Double(sent)) * 100))% loss)"
    }

    private static let processLock = NSLock()
    private static var processes: [Int32: Process] = [:]
    public static func cancelProcesses() { processLock.lock(); let active = Array(processes.values); processLock.unlock(); active.forEach { if $0.isRunning { _ = Darwin.kill($0.processIdentifier, SIGTERM) } } }
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> (output: String, status: Int32, timedOut: Bool) {
        let process = Process(); let pipe = Pipe(); let drained = DispatchSemaphore(value: 0); let outputLock = NSLock(); var data = Data()
        process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments; process.standardOutput = pipe; process.standardError = pipe
        DispatchQueue.global(qos: .utility).async { let read = pipe.fileHandleForReading.readDataToEndOfFile(); outputLock.lock(); data = read; outputLock.unlock(); drained.signal() }
        do { try process.run() } catch { return (error.localizedDescription, -1, false) }
        processLock.lock(); processes[process.processIdentifier] = process; processLock.unlock()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.03) }
        let timedOut = process.isRunning
        if timedOut { _ = Darwin.kill(process.processIdentifier, SIGTERM); Thread.sleep(forTimeInterval: 0.05); if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) } }
        process.waitUntilExit(); processLock.lock(); processes.removeValue(forKey: process.processIdentifier); processLock.unlock(); _ = drained.wait(timeout: .now() + 1); outputLock.lock(); let finalData = data; outputLock.unlock()
        return (String(data: finalData, encoding: .utf8) ?? "", process.terminationStatus, timedOut)
    }

    public static func inspectInterfaces() -> [ConnectionInterfaceInfo] {
        var result: [ConnectionInterfaceInfo] = []; var grouped: [String: [ConnectionAddress]] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ptr) == 0 else { return [] }; defer { freeifaddrs(ptr) }
        for p in sequence(first: ptr, next: { $0?.pointee.ifa_next }) {
            guard let p, let name = p.pointee.ifa_name, let addr = p.pointee.ifa_addr else { continue }
            let flags = p.pointee.ifa_flags
            guard (flags & UInt32(IFF_UP)) != 0, (flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            let family = addr.pointee.sa_family
            var text = ""
            if family == UInt8(AF_INET) { var a = sockaddr_in(); memcpy(&a, addr, MemoryLayout<sockaddr_in>.size); text = String(cString: inet_ntoa(a.sin_addr)) }
            else if family == UInt8(AF_INET6) { var a = sockaddr_in6(); memcpy(&a, addr, MemoryLayout<sockaddr_in6>.size); var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN)); _ = inet_ntop(AF_INET6, &a.sin6_addr, &buf, socklen_t(buf.count)); text = String(cString: buf) }
            guard !text.isEmpty else { continue }; let n = String(cString: name)
            grouped[n, default: []].append(ConnectionAddress(address: text, interface: n, isIPv6: family == UInt8(AF_INET6)))
        }
        result = grouped.keys.sorted().map { ConnectionInterfaceInfo(name: $0, addresses: grouped[$0] ?? []) }
        return result
    }

    public static func route() -> ConnectionRouteInfo {
        let v4 = parseRoute(run("/sbin/route", ["-n", "get", "default"], timeout: 2).output)
        return v4.gateway == nil ? parseRoute(run("/sbin/route", ["-n", "get", "-inet6", "default"], timeout: 2).output) : v4
    }
    public static func ping(_ host: String) -> (String, Int32, Bool) {
        let executable = host.contains(":") ? "/sbin/ping6" : "/sbin/ping"
        let r = run(executable, ["-n", "-c", "3", "-W", "1000", host], timeout: 5); return (r.output, r.status, r.timedOut)
    }
    public static func dns() -> Bool { let r = run("/usr/bin/dig", ["+time=2", "+tries=1", "example.com"], timeout: 3); return parseDNS(r.output) }
}

// MARK: - Row selection

public enum ConnectionSelection {
    /// Moves the highlight through `count` rows in display order without wrapping.
    public static func next(_ current: Int?, count: Int, down: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return down ? 0 : count - 1 }
        let clamped = min(max(current, 0), count - 1)
        return down ? min(clamped + 1, count - 1) : max(clamped - 1, 0)
    }
}

// MARK: - Copy logic

public struct ConnectionSnapshot: Sendable, Equatable {
    public var publicIP: String?
    public var interfaces: [ConnectionInterfaceInfo]
    public var gateway: String?
    public var routeInterface: String?
    public init(publicIP: String? = nil, interfaces: [ConnectionInterfaceInfo] = [], gateway: String? = nil, routeInterface: String? = nil) {
        self.publicIP = publicIP
        self.interfaces = interfaces
        self.gateway = gateway
        self.routeInterface = routeInterface
    }
    public var activeInterfaceName: String? {
        if let routeInterface = ConnectionCopy.clean(routeInterface) { return routeInterface }
        return interfaces.first?.name
    }
    public var localIP: String? {
        guard let name = activeInterfaceName,
              let info = interfaces.first(where: { $0.name == name }) else { return nil }
        let address = info.addresses.first(where: { !$0.isIPv6 }) ?? info.addresses.first
        return ConnectionCopy.clean(address?.address)
    }
}

public enum ConnectionCopy {
    public static func label(for key: Character) -> String? {
        switch key {
        case "1": return "Public IP"
        case "2": return "Local IP"
        case "3": return "Gateway"
        case "4": return "Interface"
        default: return nil
        }
    }

    public static func value(for key: Character, snapshot: ConnectionSnapshot) -> (label: String, value: String)? {
        guard let label = label(for: key) else { return nil }
        let raw: String?
        switch key {
        case "1": raw = snapshot.publicIP
        case "2": raw = snapshot.localIP
        case "3": raw = snapshot.gateway
        case "4": raw = snapshot.activeInterfaceName
        default: raw = nil
        }
        guard let value = clean(raw) else { return nil }
        return (label, value)
    }

    public static func copiedToast(for item: (label: String, value: String)) -> String {
        "Copied \(lowercaseFirst(item.label)) · \(item.value)"
    }

    public static func unavailableToast(for key: Character) -> String? {
        label(for: key).map { "\($0) not available yet" }
    }

    public static func rowValue(for check: ConnectionCheck, result: ConnectionCheckResult) -> String? {
        guard result.status != .running, result.status != .idle, let detail = clean(result.detail) else { return nil }
        return "\(check.rawValue): \(detail)"
    }

    public static func rowToast(for check: ConnectionCheck, result: ConnectionCheckResult) -> String? {
        guard result.status != .running, result.status != .idle, let detail = clean(result.detail) else { return nil }
        return "Copied \(lowercaseFirst(check.rawValue)) · \(detail)"
    }

    private static func lowercaseFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    static func clean(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, trimmed != "—" else { return nil }
        return trimmed
    }
}

// MARK: - Network path changes

public enum ConnectionPathStatus: String, Sendable, Equatable {
    case satisfied
    case unsatisfied
    case requiresConnection
    case unknown
}

public struct PathSignature: Sendable, Equatable {
    public let status: ConnectionPathStatus
    public let interfaceTypes: Set<String>
    public let interfaceNames: Set<String>
    public let isExpensive: Bool
    public let isConstrained: Bool

    public init(status: ConnectionPathStatus, interfaceTypes: Set<String> = [], interfaceNames: Set<String> = [], isExpensive: Bool = false, isConstrained: Bool = false) {
        self.status = status
        self.interfaceTypes = interfaceTypes
        self.interfaceNames = interfaceNames
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
    }

    public init(path: NWPath) {
        switch path.status {
        case .satisfied: status = .satisfied
        case .unsatisfied: status = .unsatisfied
        case .requiresConnection: status = .requiresConnection
        @unknown default: status = .unknown
        }
        let types: [(NWInterface.InterfaceType, String)] = [
            (.wifi, "wifi"), (.wiredEthernet, "wiredEthernet"), (.cellular, "cellular"),
            (.loopback, "loopback"), (.other, "other")
        ]
        interfaceTypes = Set(types.compactMap { path.usesInterfaceType($0.0) ? $0.1 : nil })
        interfaceNames = Set(path.availableInterfaces.map(\.name))
        isExpensive = path.isExpensive
        isConstrained = path.isConstrained
    }
}

public func shouldRefresh(old: PathSignature?, new: PathSignature) -> Bool {
    guard let old else { return false }
    return old != new
}

@MainActor public final class ConnectionDebouncer {
    private var task: Task<Void, Never>?

    public init() {}

    public func schedule(after delay: Duration = .seconds(1), _ operation: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            operation()
            self?.task = nil
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
    }
}

// MARK: - Model


enum ConnectionTab: String, CaseIterable { case connection = "Connection", devices = "Devices" }

@MainActor @Observable public final class ConnectionModel {
    var tab = ConnectionTab.connection
    let devices = DevicesModel()
    public var checks = Dictionary(uniqueKeysWithValues: ConnectionCheck.allCases.map { ($0, ConnectionCheckResult()) })
    public var interfaces: [ConnectionInterfaceInfo] = []
    public var publicIP: String?
    public var gateway: String?
    public var routeInterface: String?
    public var copied = false
    public var copiedTarget: String?
    public var notice: GlassNotice?
    public var selectedRow: Int?
    public private(set) var networkChangeMessage: String?
    public private(set) var isOffline = false
    private var noticeTask: Task<Void, Never>?
    private var networkChangeTask: Task<Void, Never>?
    private let networkDebouncer = ConnectionDebouncer()
    private var pathMonitor: NWPathMonitor?
    private var lastPathSignature: PathSignature?
    private var receivedInitialPath = false
    private var copyFeedbackTask: Task<Void, Never>?
    /// Test/host injection point; production uses the HTTPS provider below.
    public var publicIPProvider: (@Sendable () async throws -> String)?
    private var generation = 0
    private var tasks: [Task<Void, Never>] = []

    public init() {}
    public func start() { cancel(); generation += 1; let token = generation
        isOffline = false
        publicIP = nil; gateway = nil; routeInterface = nil; interfaces = []
        for check in ConnectionCheck.allCases { checks[check] = ConnectionCheckResult(status: .running, detail: "Checking…", timestamp: nil) }
        tasks = [Task { await self.runInterface(token) }, Task { await self.runRoute(token) }, Task { await self.runPublicIP(token) }, Task { await self.runDNS(token) }, Task { await self.runPings(token) }]
    }
    public func cancel() { generation += 1; tasks.forEach { $0.cancel() }; tasks.removeAll(); ConnectionDiagnostics.cancelProcesses() }

    public func startPathMonitoring() {
        stopPathMonitoring()
        receivedInitialPath = false
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let signature = PathSignature(path: path)
            Task { @MainActor [weak self] in self?.handlePathUpdate(signature) }
        }
        monitor.start(queue: DispatchQueue(label: "connection.path-monitor", qos: .utility))
    }

    public func stopPathMonitoring() {
        pathMonitor?.cancel()
        pathMonitor = nil
        networkDebouncer.cancel()
        networkChangeTask?.cancel()
        networkChangeTask = nil
        lastPathSignature = nil
        receivedInitialPath = false
    }

    private func handlePathUpdate(_ signature: PathSignature) {
        if !receivedInitialPath {
            receivedInitialPath = true
            lastPathSignature = signature
            if signature.status == .unsatisfied { setOfflineState() }
            return
        }
        let changed = shouldRefresh(old: lastPathSignature, new: signature)
        lastPathSignature = signature
        guard changed else { return }
        if signature.status == .unsatisfied { setOfflineState() }
        networkDebouncer.schedule { [weak self] in
            self?.refreshForNetworkChange(signature)
        }
    }

    private func refreshForNetworkChange(_ signature: PathSignature) {
        networkChangeTask?.cancel()
        networkChangeMessage = signature.status == .unsatisfied ? "Offline" : "Network changed · updated"
        networkChangeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.networkChangeMessage = nil
        }
        if signature.status == .unsatisfied { setOfflineState() } else { start() }
    }

    private func setOfflineState() {
        cancel()
        isOffline = true
        publicIP = nil; gateway = nil; routeInterface = nil; interfaces = []
        for check in ConnectionCheck.allCases {
            checks[check] = ConnectionCheckResult(status: .failure, detail: "Offline", timestamp: Date())
        }
    }
    private func accept(_ token: Int) -> Bool { token == generation }
    private func finish(_ check: ConnectionCheck, _ status: ConnectionCheckStatus, _ detail: String, _ token: Int) { guard accept(token) else { return }; checks[check] = ConnectionCheckResult(status: status, detail: detail, timestamp: Date()) }
    private func runInterface(_ t: Int) async { let value = await Task.detached { ConnectionDiagnostics.inspectInterfaces() }.value; guard accept(t) else { return }; interfaces = value; finish(.interface, value.isEmpty ? .failure : .success, value.isEmpty ? "No active non-loopback interface" : value.map { "\($0.name): " + $0.addresses.map(\.address).joined(separator: ", ") }.joined(separator: " · "), t) }
    private func runRoute(_ t: Int) async { let value = await Task.detached { ConnectionDiagnostics.route() }.value; guard accept(t) else { return }; gateway = value.gateway; routeInterface = value.interface; finish(.route, value.gateway == nil ? .failure : .success, value.gateway.map { "\($0) via \(value.interface ?? "unknown interface")" } ?? "No default route", t) }
    private func runPublicIP(_ t: Int) async { do { let text: String
            if let provider = publicIPProvider { text = try await provider() } else {
                let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 5; config.timeoutIntervalForResource = 8
                let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
                var request = URLRequest(url: URL(string: "https://api.ipify.org")!); request.timeoutInterval = 5
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
                text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            guard ConnectionDiagnostics.isIPAddress(text) else { throw URLError(.cannotParseResponse) }
            guard accept(t) else { return }; publicIP = text; finish(.publicIP, .success, "\(text) · provider api.ipify.org", t)
        } catch { guard accept(t) else { return }; finish(.publicIP, .failure, "Unavailable (api.ipify.org): \(error.localizedDescription)", t) } }
    private func runDNS(_ t: Int) async { let ok = await Task.detached { ConnectionDiagnostics.dns() }.value; finish(.dns, ok ? .success : .failure, ok ? "example.com resolved using system DNS" : "No DNS answer (or resolver unavailable)", t) }
    private func runPings(_ t: Int) async { let route = await Task.detached { ConnectionDiagnostics.route() }.value; if let gw = route.gateway { let r = await Task.detached { ConnectionDiagnostics.ping(gw) }.value; let p = ConnectionDiagnostics.parsePing(r.0); finish(.gateway, p.received > 0 ? .success : .failure, p.received > 0 ? "\(p.averageMS.map { String(format: "%.1f ms", $0) } ?? "reachable") · \(ConnectionDiagnostics.formatLoss(sent: p.sent, received: p.received))" : "Gateway did not reply", t) } else { finish(.gateway, .failure, "No default route to test", t) }; guard accept(t) else { return }; let interfaces = await Task.detached { ConnectionDiagnostics.inspectInterfaces() }.value; guard interfaces.flatMap(\.addresses).contains(where: { !$0.isIPv6 }) else { finish(.internet, .failure, "IPv4-only probe unavailable on an IPv6-only interface", t); return }; let r = await Task.detached { ConnectionDiagnostics.ping("1.1.1.1") }.value; let p = ConnectionDiagnostics.parsePing(r.0); finish(.internet, p.received > 0 ? .success : .failure, p.received > 0 ? "\(p.averageMS.map { String(format: "%.1f ms", $0) } ?? "reachable") · \(ConnectionDiagnostics.formatLoss(sent: p.sent, received: p.received))" : "1.1.1.1 did not reply", t) }
    public var snapshot: ConnectionSnapshot { ConnectionSnapshot(publicIP: publicIP, interfaces: interfaces, gateway: gateway, routeInterface: routeInterface) }

    func show(_ next: ConnectionTab) {
        tab = next
        guard next == .devices else { return }
        devices.gateway = { [weak self] in self?.gateway }
        devices.startIfNeeded()
    }

    public func moveSelection(down: Bool) {
        selectedRow = ConnectionSelection.next(selectedRow, count: ConnectionCheck.allCases.count, down: down)
    }

    public func selectRow(_ check: ConnectionCheck) {
        selectedRow = ConnectionCheck.allCases.firstIndex(of: check)
    }

    public func copySelectedRow() -> Bool {
        guard let selectedRow, ConnectionCheck.allCases.indices.contains(selectedRow) else { return false }
        copyRow(ConnectionCheck.allCases[selectedRow])
        return true
    }

    public func copyResults() {
        let lines = ConnectionCheck.allCases.map { "\($0.rawValue): \(checks[$0]?.detail ?? "")" }
        writePasteboard(lines.joined(separator: "\n"))
        copied = true
        markCopied("report")
        showNotice(GlassNotice(title: "Copied", label: "Full report", value: "All checks", isSuccess: true))
        Task { [weak self] in try? await Task.sleep(for: .milliseconds(1200)); self?.copied = false }
    }

    public func copySummary(_ key: Character) {
        if let item = ConnectionCopy.value(for: key, snapshot: snapshot) {
            writePasteboard(item.value)
            markCopied("summary-\(key)")
            showNotice(GlassNotice(title: "Copied", label: item.label, value: item.value, isSuccess: true))
        } else if let label = ConnectionCopy.label(for: key) {
            showNotice(GlassNotice(title: "Not available yet", label: label, value: "No value yet", isSuccess: false))
        }
    }

    public func copyRow(_ check: ConnectionCheck) {
        let result = checks[check] ?? ConnectionCheckResult()
        if let text = ConnectionCopy.rowValue(for: check, result: result) {
            writePasteboard(text)
            markCopied("row-\(check.rawValue)")
            showNotice(GlassNotice(title: "Copied", label: check.rawValue, value: result.detail, isSuccess: true))
        } else {
            showNotice(GlassNotice(title: "Not available yet", label: check.rawValue, value: "No result yet", isSuccess: false))
        }
    }

    private func writePasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    private func markCopied(_ target: String) {
        copiedTarget = target
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            if self?.copiedTarget == target { self?.copiedTarget = nil }
        }
    }

    private func showNotice(_ notice: GlassNotice) {
        self.notice = notice
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}

// MARK: - Window and view

private final class ConnectionPanel: NSPanel { override var canBecomeKey: Bool { true }; override func performClose(_ sender: Any?) { close() }; override func cancelOperation(_ sender: Any?) { performClose(sender) } }

@MainActor public final class ConnectionWindow: NSObject, NSWindowDelegate {
    private static var current: ConnectionWindow?; private let window: NSWindow; private let model = ConnectionModel(); private var escapeMonitor: Any?
    static func showFromLauncher(tab: ConnectionTab) { let screen = NSApp.keyWindow?.screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main; Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); let controller = current ?? ConnectionWindow(); current = controller; controller.place(on: screen); controller.front(); controller.model.startPathMonitoring(); controller.model.start(); controller.model.show(tab) } }
    public static func showFromLauncher() { showFromLauncher(tab: .connection) }
    private override init() {
        let panel = ConnectionPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 660), styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        window = panel
        super.init()
        panel.title = "connection"
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        GlassChromeWindow.configure(panel)
        panel.delegate = self
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            if e.keyCode == 53 {
                if self.model.tab == .devices, self.model.devices.handle(.escape, typing: true) { return nil }
                self.window.performClose(nil); return nil
            }
            let toolKey = ToolKey(e)
            if toolKey == .tab { self.model.show(self.model.tab == .connection ? .devices : .connection); return nil }
            if self.model.tab == .devices { return self.model.devices.handle(toolKey, typing: self.window.firstResponder is NSTextView) ? nil : e }
            // Arrow/Return carry .function/.numericPad; only these explicit modifiers count.
            let flags = e.modifierFlags.intersection([.shift, .option, .control, .command])
            if flags.isEmpty {
                switch e.keyCode {
                case 125:
                    self.model.moveSelection(down: true)
                    return nil
                case 126:
                    self.model.moveSelection(down: false)
                    return nil
                case 36, 76:
                    return self.model.copySelectedRow() ? nil : e
                default:
                    break
                }
            }
            guard flags.isEmpty || flags == .command else { return e }
            guard let raw = e.charactersIgnoringModifiers?.lowercased(), let key = raw.first else { return e }
            switch key {
            case "1", "2", "3", "4":
                self.model.copySummary(key)
                return nil
            case "c":
                guard flags == .command else { return e }
                self.model.copyResults()
                return nil
            case "r":
                guard !self.model.checks.values.contains(where: { $0.status == .running }) else { return nil }
                self.model.start()
                return nil
            default:
                return e
            }
        }
        if #available(macOS 26.0, *) {
            let hosting = NSHostingController(rootView: ConnectionView(model: model))
            GlassChromeWindow.size(panel, to: hosting)
        } else {
            panel.center()
        }
    }
    private func place(on screen: NSScreen?) { if let screen { let r = screen.visibleFrame; window.setFrameOrigin(NSPoint(x: r.midX - window.frame.width / 2, y: r.midY - window.frame.height / 2)) } }
    private func front() { NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.orderFrontRegardless() }
    public func windowDidResize(_ notification: Notification) { GlassChromeWindow.invalidateShadow(window) }
    public func windowWillClose(_ notification: Notification) { model.stopPathMonitoring(); model.cancel(); model.devices.cancel(); model.selectedRow = nil; if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }; Self.current = nil }
}

@available(macOS 26.0, *)
public struct ConnectionView: View {
    @Bindable var model: ConnectionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let publicTint = Color.indigo
    private let localTint = Color.cyan
    private let gatewayTint = Color.purple
    private let interfaceTint = Color.teal

    public init(model: ConnectionModel) { self.model = model }
    private var snapshot: ConnectionSnapshot { model.snapshot }

    public var body: some View {
        GlassChrome {
            VStack(alignment: .leading, spacing: 14) {
                header
                // The connection page stays laid out underneath, so both tabs share one window size.
                VStack(alignment: .leading, spacing: 14) {
                    summary
                    VStack(spacing: 8) {
                        ForEach(Array(ConnectionCheck.allCases.enumerated()), id: \.element) { index, check in
                            row(check, index: index)
                        }
                    }
                    footer
                }
                .opacity(model.tab == .connection ? 1 : 0)
                .allowsHitTesting(model.tab == .connection)
                .accessibilityHidden(model.tab != .connection)
                .overlay { if model.tab == .devices { DevicesView(model: model.devices) } }
            }
            .padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 22)
        }
        .frame(width: 640)
        .overlay { if let notice = model.devices.notice.current { GlassNoticeView(notice: notice).id(notice.id).transition(.opacity) } }
        // Outside the GlassEffectContainer: inside it, the popup's glass morphs out of the nearest
        // glass control (the ⌘C button) and appears to fly in from the bottom right.
        .overlay(alignment: .center) {
            if let notice = model.notice {
                GlassNoticeView(notice: notice)
                    .id(notice.id)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.78), value: model.notice)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.25), value: model.networkChangeMessage)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("connection").font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(model.tab == .connection ? "A focused snapshot of this Mac’s network path." : "\(model.devices.devices.count) devices on this network.").font(.caption).foregroundStyle(.glassSecondary)
                if let message = model.networkChangeMessage {
                    Text(message)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(model.isOffline ? .red : .glassSecondary)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Picker("View", selection: Binding(get: { model.tab }, set: { model.show($0) })) {
                    ForEach(ConnectionTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190).help("Press Tab to switch")
                Button { if model.tab == .connection { model.start() } else { model.devices.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.glass)
                    .disabled(model.checks.values.contains { $0.status == .running })
                    .help("Refresh (R or ⌘R)")
                    .accessibilityLabel("Refresh")
            }
        }
    }

    private var summary: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            summaryCard(key: "1", title: "Public IP", icon: "globe", tint: publicTint)
            summaryCard(key: "2", title: "Local IP", icon: "desktopcomputer", tint: localTint)
            summaryCard(key: "3", title: "Gateway", icon: "arrow.triangle.branch", tint: gatewayTint)
            summaryCard(key: "4", title: "Interface", icon: "network", tint: interfaceTint)
        }
    }

    private func summaryCard(key: Character, title: String, icon: String, tint: Color) -> some View {
        let value = ConnectionCopy.value(for: key, snapshot: snapshot)?.value
        let available = value != nil
        let isCopied = model.copiedTarget == "summary-\(key)"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(tint.opacity(0.16)).frame(width: 24, height: 24)
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                }
                Text(title).font(.caption).foregroundStyle(.glassSecondary).lineLimit(1)
                Spacer(minLength: 4)
                keycap(String(key))
                Button { model.copySummary(key) } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc").frame(width: 14, height: 14)
                }
                .buttonStyle(.glass).controlSize(.small)
                .help("Copy \(title)")
                .accessibilityLabel("Copy \(title)")
            }
            Text(value ?? "—")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .foregroundStyle(available ? Color.primary : .glassSecondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(tint.opacity(0.16), lineWidth: 1))
    }

    private func row(_ check: ConnectionCheck, index: Int) -> some View {
        let result = model.checks[check] ?? ConnectionCheckResult()
        let tint = statusTint(result.status)
        let isCopied = model.copiedTarget == "row-\(check.rawValue)"
        let isSelected = model.selectedRow == index
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.14)).frame(width: 26, height: 26)
                if result.status == .running {
                    ProgressView().controlSize(.mini).tint(tint)
                } else {
                    Image(systemName: statusIcon(result.status)).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.rawValue).font(.subheadline.weight(.medium))
                detailText(check, result.detail).lineLimit(2)
            }
            Spacer(minLength: 8)
            if let date = result.timestamp {
                Text(date, style: .time).font(.caption2).foregroundStyle(.glassTertiary).monospacedDigit()
            }
            Button { model.copyRow(check) } label: {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc").frame(width: 14, height: 14)
            }
            .buttonStyle(.glass).controlSize(.small)
            .help("Copy \(check.rawValue)")
            .accessibilityLabel("Copy \(check.rawValue)")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(isSelected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isSelected ? Color.accentColor.opacity(0.9) : .clear, lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture { model.selectRow(check) }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78), value: model.selectedRow)
    }

    private func statusTint(_ status: ConnectionCheckStatus) -> Color {
        switch status {
        case .success: return .green
        case .running: return .orange
        case .failure: return .red
        case .idle: return .glassSecondary
        }
    }

    private func statusIcon(_ status: ConnectionCheckStatus) -> String {
        switch status {
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.triangle.fill"
        case .running: return "progress.indicator"
        case .idle: return "circle"
        }
    }

    private func detailText(_ check: ConnectionCheck, _ detail: String) -> Text {
        if (check == .gateway || check == .internet), let separator = detail.range(of: " · ") {
            let latency = String(detail[..<separator.lowerBound])
            let rest = String(detail[separator.upperBound...])
            let latencyText = Text(latency)
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundColor(.primary)
            let restText = Text(" · " + rest).font(.caption).foregroundColor(.glassSecondary)
            return Text("\(latencyText)\(restText)")
        }
        return Text(detail).font(.caption).foregroundColor(.glassSecondary)
    }

    private var footer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Public IP uses HTTPS via api.ipify.org. Ping tests use at most 3 packets; no network settings are changed.")
                    .font(.caption2).foregroundStyle(.glassTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tab devices · 1–4 copy a card · ↑↓ select · ↩ copy · ⌘C copy report · R refresh")
                    .font(.caption2).foregroundStyle(.glassTertiary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                keycap("⌘C")
                Button { model.copyResults() } label: { Image(systemName: model.copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(.glass).controlSize(.small)
                    .help("Copy full report (⌘C)")
                    .accessibilityLabel("Copy full report")
            }
        }
        .padding(.top, 2)
    }

    private func keycap(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.glassSecondary)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .accessibilityHidden(true)
    }

}

