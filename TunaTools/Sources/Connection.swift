import AppKit
import SwiftUI
import Observation
import Foundation
import Darwin
import OSLog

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

// MARK: - Model

@MainActor @Observable public final class ConnectionModel {
    public var checks = Dictionary(uniqueKeysWithValues: ConnectionCheck.allCases.map { ($0, ConnectionCheckResult()) })
    public var interfaces: [ConnectionInterfaceInfo] = []
    public var publicIP: String?
    public var gateway: String?
    public var routeInterface: String?
    public var copied = false
    /// Test/host injection point; production uses the HTTPS provider below.
    public var publicIPProvider: (@Sendable () async throws -> String)?
    private var generation = 0
    private var tasks: [Task<Void, Never>] = []

    public init() {}
    public func start() { cancel(); generation += 1; let token = generation
        publicIP = nil; gateway = nil; routeInterface = nil; interfaces = []
        for check in ConnectionCheck.allCases { checks[check] = ConnectionCheckResult(status: .running, detail: "Checking…", timestamp: nil) }
        tasks = [Task { await self.runInterface(token) }, Task { await self.runRoute(token) }, Task { await self.runPublicIP(token) }, Task { await self.runDNS(token) }, Task { await self.runPings(token) }]
    }
    public func cancel() { generation += 1; tasks.forEach { $0.cancel() }; tasks.removeAll(); ConnectionDiagnostics.cancelProcesses() }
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
    public func copyResults() { let lines = ConnectionCheck.allCases.map { "\($0.rawValue): \(checks[$0]?.detail ?? "")" }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string); copied = true; Task { try? await Task.sleep(for: .seconds(1)); copied = false } }
}

// MARK: - Window and view

private final class ConnectionPanel: NSPanel { override var canBecomeKey: Bool { true }; override func cancelOperation(_ sender: Any?) { performClose(sender) } }

@MainActor public final class ConnectionWindow: NSObject, NSWindowDelegate {
    private static var current: ConnectionWindow?; private let window: NSWindow; private let model = ConnectionModel(); private var escapeMonitor: Any?
    public static func showFromLauncher() { let screen = NSApp.keyWindow?.screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main; Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); let controller = current ?? ConnectionWindow(); current = controller; controller.place(on: screen); controller.front(); controller.model.start() } }
    private override init() { let panel = ConnectionPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 680), styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false); window = panel; super.init(); panel.title = "connection"; panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true; panel.hidesOnDeactivate = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.isReleasedWhenClosed = false; panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]; panel.delegate = self; for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }; escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in guard let self, e.keyCode == 53, e.window === self.window else { return e }; self.window.performClose(nil); return nil }; if #available(macOS 26.0, *) { panel.contentViewController = NSHostingController(rootView: ConnectionView(model: model)) }; panel.center() }
    private func place(on screen: NSScreen?) { if let screen { let r = screen.visibleFrame; window.setFrameOrigin(NSPoint(x: r.midX - window.frame.width / 2, y: r.midY - window.frame.height / 2)) } }
    private func front() { NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.orderFrontRegardless() }
    public func windowWillClose(_ notification: Notification) { model.cancel(); if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }; Self.current = nil }
}

@available(macOS 26.0, *)
public struct ConnectionView: View {
    @Bindable var model: ConnectionModel
    public init(model: ConnectionModel) { self.model = model }
    public var body: some View { GlassEffectContainer(spacing: 14) { ScrollView { VStack(alignment: .leading, spacing: 18) { header; summary; ForEach(ConnectionCheck.allCases, id: \.self) { check in row(check) }; footer }.padding(26) }.background(.thinMaterial, in: RoundedRectangle(cornerRadius: 28)).glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28)) }.padding(12).frame(width: 620).ignoresSafeArea(.container, edges: .top) }
    private var header: some View { HStack { VStack(alignment: .leading, spacing: 4) { Text("connection").font(.system(size: 25, weight: .semibold, design: .rounded)); Text("A focused snapshot of this Mac’s network path.").font(.callout).foregroundStyle(.secondary) }; Spacer(); Button { model.start() } label: { Label("Refresh", systemImage: "arrow.clockwise") }.buttonStyle(.glass).disabled(model.checks.values.contains { $0.status == .running }) } }
    private var summary: some View { HStack(spacing: 12) { summaryItem("Active interface", model.routeInterface ?? model.interfaces.first?.name ?? "—", "network"); summaryItem("Public IP", model.publicIP ?? "—", "globe"); summaryItem("Gateway", model.gateway ?? "—", "arrow.triangle.branch") }.padding(14).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 18)) }
    private func summaryItem(_ title: String, _ value: String, _ icon: String) -> some View { VStack(alignment: .leading, spacing: 6) { Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary); Text(value).font(.system(size: 14, weight: .medium, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7) }.frame(maxWidth: .infinity, alignment: .leading) }
    private func row(_ check: ConnectionCheck) -> some View { let r = model.checks[check] ?? ConnectionCheckResult(); return HStack(spacing: 12) { Image(systemName: r.status == .running ? "progress.indicator" : r.status == .success ? "checkmark.circle.fill" : r.status == .failure ? "exclamationmark.triangle.fill" : "circle").foregroundStyle(r.status == .success ? .green : r.status == .failure ? .orange : .secondary); VStack(alignment: .leading, spacing: 3) { Text(check.rawValue).font(.subheadline.weight(.medium)); Text(r.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }; Spacer(); if r.status == .running { ProgressView().controlSize(.small) }; if let date = r.timestamp { Text(date, style: .time).font(.caption2).foregroundStyle(.tertiary) } }.padding(.vertical, 3) }
    private var footer: some View { HStack { Text("Public IP uses HTTPS via api.ipify.org. Ping tests use at most 3 packets; no network settings are changed.").font(.caption2).foregroundStyle(.tertiary); Spacer(); Button { model.copyResults() } label: { Image(systemName: model.copied ? "checkmark" : "doc.on.doc") }.buttonStyle(.glass).help("Copy results") }.padding(.top, 3) }
}
