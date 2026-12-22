import AppKit
import SwiftUI
import Combine
import Foundation
import Darwin

// MARK: - Discovery

struct PortsSocket: Identifiable, Equatable, Sendable {
    let id: String
    let port: Int
    let address: String
    let processName: String
    let pid: Int32
    let uid: uid_t
    let executable: String
    let startTime: String
    let parentPID: Int32

    var endpoint: String {
        let host = address == "*" || address == "0.0.0.0" || address == "::" ? "localhost" : address
        let safeHost = host.hasPrefix("[") ? host : (host.contains(":") ? "[\(host)]" : host)
        return "http://\(safeHost):\(port)"
    }
}

enum PortsParser {
    // lsof -F uses one record per field: p PID, c command, a address, n name, u uid.
    static func parseLsof(_ text: String) -> [PortsSocket] {
        var fields: [Character: String] = [:]
        var sockets: [PortsSocket] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let key = line.first else { continue }
            let value = String(line.dropFirst())
            if key == "p" { fields = [key: value] } else { fields[key] = value }
            // n is a socket record. Do not retain just one n per PID: lsof emits
            // one n (and often one f) for every listening endpoint.
            guard key == "n", let pid = fields["p"].flatMap(Int32.init),
                  let port = port(from: value), let address = address(from: value),
                  let command = fields["c"], !command.isEmpty else { continue }
            let uid = fields["u"].flatMap { uid_t(String($0)) } ?? 0
            let socket = PortsSocket(id: "\(pid):\(address):\(port)", port: port, address: address,
                                     processName: command, pid: pid, uid: uid, executable: "", startTime: "", parentPID: 0)
            if !sockets.contains(where: { $0.id == socket.id }) { sockets.append(socket) }
        }
        return sockets.sorted { ($0.port, $0.address, $0.processName) < ($1.port, $1.address, $1.processName) }
    }

    private static func port(from name: String) -> Int? {
        let value = name.split(separator: ":").last.flatMap { Int($0) }
        return value.flatMap { (1...65535).contains($0) ? $0 : nil }
    }
    private static func address(from name: String) -> String? {
        guard let colon = name.lastIndex(of: ":") else { return nil }
        let host = String(name[..<colon])
        return host.isEmpty ? "*" : host
    }
}

enum PortsOrdering {
    static func parsedStartTime(_ startTime: String) -> (seconds: Int64, microseconds: Int64)? {
        let parts = startTime.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let seconds = Int64(parts[0]), let microseconds = Int64(parts[1]),
              seconds >= 0, microseconds >= 0, microseconds < 1_000_000 else { return nil }
        return (seconds, microseconds)
    }

    static func startDate(_ startTime: String) -> Date? {
        guard let parsed = parsedStartTime(startTime) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(parsed.seconds) + TimeInterval(parsed.microseconds) / 1_000_000)
    }

    static func newestFirst(_ sockets: [PortsSocket]) -> [PortsSocket] {
        sockets.sorted { lhs, rhs in
            let left = parsedStartTime(lhs.startTime)
            let right = parsedStartTime(rhs.startTime)
            switch (left, right) {
            case let (l?, r?):
                if l.seconds != r.seconds { return l.seconds > r.seconds }
                if l.microseconds != r.microseconds { return l.microseconds > r.microseconds }
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): break
            }
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.address < rhs.address
        }
    }

    static func relativeAge(startTime: String, now: Date = Date()) -> String? {
        guard let date = startDate(startTime) else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func relativeAge(for socket: PortsSocket, now: Date = Date()) -> String? {
        relativeAge(startTime: socket.startTime, now: now)
    }
}

private final class PortsCommandJob {
    private let path: String, arguments: [String], timeout: TimeInterval
    private let lock = NSLock()
    private var process: Process?, output = Data(), finished = false
    private var continuation: CheckedContinuation<String, Error>?
    init(path: String, arguments: [String], timeout: TimeInterval) { self.path = path; self.arguments = arguments; self.timeout = timeout }
    func start(_ continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
        let process = Process(), stdout = Pipe(), stderr = Pipe()
        self.process = process; process.executableURL = URL(fileURLWithPath: path); process.arguments = arguments
        process.standardOutput = stdout; process.standardError = stderr
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in self?.lock.lock(); self?.output.append(handle.availableData); self?.lock.unlock() }
        stderr.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        process.terminationHandler = { [weak self] child in self?.ended(child, stdout: stdout, stderr: stderr) }
        do { try process.run() } catch { finish(.failure(error)); return }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self, weak process] in
            guard let self, let process, process.isRunning else { return }
            process.terminate(); self.finish(.failure(PortsError.commandTimedOut))
        }
        if Task.isCancelled { cancel() }
    }
    func cancel() { process?.terminate(); finish(.failure(CancellationError())) }
    private func ended(_ child: Process, stdout: Pipe, stderr: Pipe) {
        stdout.fileHandleForReading.readabilityHandler = nil; stderr.fileHandleForReading.readabilityHandler = nil
        lock.lock(); output.append(stdout.fileHandleForReading.readDataToEndOfFile()); lock.unlock()
        let status = child.terminationStatus
        if status == 0 || (status == 1 && path == "/usr/sbin/lsof") { finish(.success(String(decoding: output, as: UTF8.self))) }
        else { finish(.failure(PortsError.cannotVerify)) }
    }
    private func finish(_ result: Result<String, Error>) {
        lock.lock(); guard !finished else { lock.unlock(); return }; finished = true; let continuation = self.continuation; self.continuation = nil; lock.unlock()
        continuation?.resume(with: result)
    }
}

private enum PortsCommand {
    static func run(_ path: String, arguments: [String], timeout: TimeInterval = 2) async throws -> String {
        let job = PortsCommandJob(path: path, arguments: arguments, timeout: timeout)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in job.start(continuation) }
        }, onCancel: { job.cancel() })
    }
}

enum PortsError: LocalizedError {
    case commandTimedOut, cannotVerify, protectedProcess, socketChanged, notCurrentUser
    var errorDescription: String? {
        switch self {
        case .commandTimedOut: "The socket scan took too long."
        case .cannotVerify: "The process identity could not be verified safely."
        case .protectedProcess: "This protected process cannot be stopped."
        case .socketChanged: "The listening socket changed; nothing was stopped."
        case .notCurrentUser: "Only a process owned by the current user may be stopped."
        }
    }
}

enum PortsDiscovery {
    static func sockets() async throws -> [PortsSocket] {
        let raw = try await PortsCommand.run("/usr/sbin/lsof", arguments: ["-nP", "-F", "pcuna", "-iTCP", "-sTCP:LISTEN"])
        let parsed = PortsParser.parseLsof(raw)
        return try await withThrowingTaskGroup(of: PortsSocket?.self) { group in
            for socket in parsed { group.addTask { await enrich(socket) } }
            var result: [PortsSocket] = []
            for try await item in group { if let item { result.append(item) } }
            return PortsOrdering.newestFirst(result)
        }
    }

    private static func enrich(_ socket: PortsSocket) async -> PortsSocket? {
        guard let identity = try? await PortsProcessIdentity.read(pid: socket.pid) else { return nil }
        return PortsSocket(id: socket.id, port: socket.port, address: socket.address,
                           processName: socket.processName, pid: socket.pid, uid: identity.uid,
                           executable: identity.executable, startTime: identity.startTime, parentPID: identity.parentPID)
    }
}

struct PortsProcessIdentity: Sendable, Equatable {
    let pid: Int32, parentPID: Int32, uid: uid_t, command: String, executable: String, startTime: String
    static func read(pid: Int32) async throws -> PortsProcessIdentity {
        let ps = try await PortsCommand.run("/bin/ps", arguments: ["-p", "\(pid)", "-o", "pid=,ppid=,uid=,comm=,lstart="], timeout: 1)
        guard let line = ps.split(whereSeparator: \.isNewline).first else { throw PortsError.cannotVerify }
        let parts = line.split(maxSplits: 4, whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count == 5, let actualPID = Int32(parts[0]), actualPID == pid else { throw PortsError.cannotVerify }
        let command = String(parts[3])
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { throw PortsError.cannotVerify }
        let executable = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var bsd = proc_bsdinfo()
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, infoSize) == infoSize else { throw PortsError.cannotVerify }
        let nativeStart = "\(bsd.pbi_start_tvsec):\(bsd.pbi_start_tvusec)"
        return PortsProcessIdentity(pid: actualPID, parentPID: Int32(bsd.pbi_ppid), uid: bsd.pbi_uid, command: command, executable: executable, startTime: nativeStart)
    }
}

// MARK: - Selection and web endpoint rules

enum PortsSelection {
    static func next(_ current: Int?, count: Int, down: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return down ? 0 : count - 1 }
        let clamped = min(max(current, 0), count - 1)
        return down ? min(clamped + 1, count - 1) : max(clamped - 1, 0)
    }
}

enum PortsWeb {
    static func isLikelyWeb(port: Int, processName: String) -> Bool {
        let process = processName.lowercased()
        if process.contains("controlcenter") && [5000, 7000].contains(port) { return false }
        if [22, 53, 3306, 5432, 6379, 27017].contains(port) { return false }
        let common = port == 80 || port == 443 || (3000...3999).contains(port) || (4000...4999).contains(port) || (5000...5999).contains(port) || (8000...8999).contains(port) || (9000...9999).contains(port)
        if common { return true }
        let servers = ["node", "bun", "deno", "python", "ruby", "php", "vite", "next", "java", "gradle"]
        return servers.contains { process == $0 || process.hasPrefix($0) }
    }
}

func newIDs(previous: [PortsSocket], current: [PortsSocket]) -> Set<String> {
    let old = Set(previous.map(\.id))
    return Set(current.map(\.id).filter { !old.contains($0) })
}

// MARK: - Model and UI

@MainActor final class PortsModel: ObservableObject {
    @Published var sockets: [PortsSocket] = []
    @Published var search = ""
    @Published var selected: PortsSocket?
    @Published var confirmation: PortsSocket?
    @Published var message: String?
    @Published var notice: GlassNotice?
    @Published var isLoading = false
    private var work: Task<Void, Never>?
    private var liveRefresh: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var highlighted = Set<String>()
    var filtered: [PortsSocket] { sockets.filter { search.isEmpty || "\($0.port) \($0.address) \($0.processName) \($0.pid)".localizedCaseInsensitiveContains(search) } }
    var highlightedIDs: Set<String> { highlighted }

    func refresh() {
        guard work == nil else { return }
        let previous = sockets
        work = Task { [weak self] in
            guard let self else { return }
            isLoading = true; message = nil
            do {
                let result = try await PortsDiscovery.sockets(); guard !Task.isCancelled else { return }
                let added = previous.isEmpty ? Set<String>() : newIDs(previous: previous, current: result)
                sockets = result
                highlighted = added
                if let old = selected { selected = result.first(where: { $0.id == old.id }) ?? filtered.first } else if selected == nil { selected = result.first }
                if result.isEmpty { message = "No TCP listening sockets found." }
                if !added.isEmpty { Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(2)); self?.highlighted.subtract(added) } }
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
            isLoading = false; work = nil
        }
    }
    func beginLiveRefresh() {
        liveRefresh?.cancel()
        liveRefresh = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3)); guard !Task.isCancelled else { return }; if self?.confirmation == nil { self?.refresh() } }
        }
    }
    func moveSelection(down: Bool) {
        let index = PortsSelection.next(selected.flatMap { item in filtered.firstIndex(where: { $0.id == item.id }) }, count: filtered.count, down: down)
        if let index { selected = filtered[index] }
    }
    func askToStop() { if let selected { confirmation = selected } }
    func stopConfirmed() {
        guard let target = confirmation else { return }; confirmation = nil
        work = Task { [weak self] in
            do { try await PortsSafety.stop(target); self?.message = "Sent SIGTERM to \(target.processName) (PID \(target.pid))."; self?.work = nil; self?.refresh() }
            catch { self?.message = error.localizedDescription; self?.work = nil }
        }
    }
    func copy(_ socket: PortsSocket) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(socket.endpoint, forType: .string)
        noticeTask?.cancel(); notice = GlassNotice(title: "Copied", label: socket.processName, value: socket.endpoint, isSuccess: true)
        noticeTask = Task { [weak self] in try? await Task.sleep(for: .milliseconds(1200)); guard !Task.isCancelled else { return }; self?.notice = nil }
    }
    func cancel() { work?.cancel(); liveRefresh?.cancel(); noticeTask?.cancel(); work = nil; liveRefresh = nil }
}

enum PortsSafety {
    static func stop(_ target: PortsSocket) async throws {
        guard target.pid != getpid(), target.pid != getppid(), target.uid == getuid() else { throw PortsError.notCurrentUser }
        let identity = try await PortsProcessIdentity.read(pid: target.pid)
        guard identity.pid == target.pid, identity.uid == getuid(), identity.startTime == target.startTime,
              identity.executable == target.executable else { throw PortsError.cannotVerify }
        guard isDevelopmentProcess(identity) else { throw PortsError.protectedProcess }
        let current = try await PortsDiscovery.sockets()
        guard !Task.isCancelled, current.contains(where: { $0.pid == target.pid && $0.port == target.port && $0.address == target.address && $0.startTime == target.startTime && $0.executable == target.executable }) else { throw PortsError.socketChanged }
        // Re-read native identity after the socket scan, immediately before signaling.
        let finalIdentity = try await PortsProcessIdentity.read(pid: target.pid)
        guard !Task.isCancelled, finalIdentity == identity, kill(target.pid, SIGTERM) == 0 else { throw PortsError.cannotVerify }
    }

    private static func isFrameworkHostedPython(_ path: String) -> Bool {
        guard path.contains("/Python.framework/Versions/") || path.contains("/Python3.framework/Versions/"),
              path.hasSuffix("/Resources/Python.app/Contents/MacOS/Python"),
              !path.hasPrefix("/System/") else { return false }
        // Allow python.org's /Library/Frameworks/Python.framework install, but keep other /Library paths protected.
        if path.hasPrefix("/Library/") {
            return path.hasPrefix("/Library/Frameworks/Python.framework/Versions/")
        }
        return true
    }

    static func isDevelopmentProcess(_ identity: PortsProcessIdentity) -> Bool {
        let path = identity.executable
        if isFrameworkHostedPython(path) { return true }
        guard !path.contains(".app/") else { return false }
        let basename = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        // Interpreters are development runtimes even when the vendor installs them in a system prefix.
        if ["python", "python3", "node", "ruby", "swift", "swiftc"].contains(basename) { return true }
        guard !path.hasPrefix("/System/"), !path.hasPrefix("/Library/"), !path.hasPrefix("/usr/libexec/"),
              !path.hasPrefix("/bin/"), !path.hasPrefix("/sbin/") else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") || path.hasPrefix("/usr/local/bin/") || path.hasPrefix("/opt/homebrew/bin/")
    }
}

@available(macOS 26.0, *)
struct PortsView: View {
    @ObservedObject var model: PortsModel
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GlassChrome {
            VStack(alignment: .leading, spacing: 14) {
                HStack { VStack(alignment: .leading) { Text("ports").font(.system(size: 24, weight: .semibold, design: .rounded)); HStack(spacing: 6) { Text("TCP listeners on this Mac").font(.caption).foregroundStyle(.glassSecondary); Text("·").font(.caption).foregroundStyle(.glassSecondary); Text("Newest first").font(.caption).foregroundStyle(.glassSecondary) } }; Spacer(); Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.glass).disabled(model.isLoading).help("Refresh (⌘R)") }
                HStack(spacing: 8) { Image(systemName: "magnifyingglass").foregroundStyle(.primary.opacity(0.7)); TextField("Filter port, address, process, or PID", text: $model.search).textFieldStyle(.plain).focused($searchFocused); if !model.search.isEmpty { Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) } }.padding(.horizontal, 12).padding(.vertical, 10).background(.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(searchFocused ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.18), lineWidth: 1))
                if model.isLoading && model.sockets.isEmpty { ProgressView("Scanning listening sockets…").frame(maxWidth: .infinity) }
                ScrollViewReader { proxy in ScrollView { LazyVStack(spacing: 6) { ForEach(model.filtered) { socket in row(socket) } } }.frame(minHeight: 120, maxHeight: 470).onChange(of: model.selected?.id) { _, id in if let id { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } } } }
                if model.filtered.isEmpty && !model.isLoading { Text(model.message ?? "No sockets match this filter.").foregroundStyle(.glassSecondary).frame(maxWidth: .infinity).padding(.vertical, 28) }
                if let message = model.message, !model.filtered.isEmpty { Text(message).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
                if let confirmation = model.confirmation { confirmationView(confirmation) }
                HStack { Text("↑↓ select · ↩ open · ⌘C copy · ⌘⌫ stop · ⌘R refresh · Esc close").font(.caption2).foregroundStyle(.glassTertiary); Spacer(); Button("Stop Process", systemImage: "stop.fill") { model.askToStop() }.buttonStyle(.glassProminent).tint(.red).disabled(model.selected == nil) }
            }.padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 22)
        }.frame(width: 700).overlay(alignment: .center) { if let notice = model.notice { GlassNoticeView(notice: notice).id(notice.id).transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8))) } }.animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.78), value: model.notice).onAppear { if model.sockets.isEmpty { model.refresh() }; model.beginLiveRefresh() }
    }
    private func row(_ socket: PortsSocket) -> some View {
        let isSelected = model.selected?.id == socket.id; let web = PortsWeb.isLikelyWeb(port: socket.port, processName: socket.processName); let age = PortsOrdering.relativeAge(for: socket); let detail = age.map { "PID \(socket.pid) · started \($0)" } ?? "PID \(socket.pid)"
        return HStack(spacing: 12) { VStack(alignment: .leading, spacing: 3) { Text(verbatim: "\(socket.port)").font(.system(.body, design: .monospaced)).bold(); Text(socket.address).font(.caption).foregroundStyle(.glassSecondary) }.frame(width: 135, alignment: .leading); VStack(alignment: .leading) { Text(socket.processName).lineLimit(1); Text(detail).font(.caption).foregroundStyle(.glassSecondary) }; Spacer(); if web { Button("Open") { NSWorkspace.shared.open(URL(string: socket.endpoint)!) }.buttonStyle(.glass).controlSize(.small).help(socket.endpoint) }; Button { model.copy(socket) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.glass).controlSize(.small).accessibilityLabel("Copy endpoint") }.padding(10).background(isSelected ? Color.accentColor.opacity(0.16) : (model.highlightedIDs.contains(socket.id) ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045)), in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle()).id(socket.id).onTapGesture { model.selected = socket }.accessibilityAddTraits(isSelected ? .isSelected : []).animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: model.highlightedIDs.contains(socket.id))
    }
    private func confirmationView(_ socket: PortsSocket) -> some View { VStack(alignment: .leading, spacing: 8) { Text("Stop \(socket.processName)?").font(.headline); Text("Send SIGTERM to \(socket.processName) (PID \(socket.pid)) listening on port \(socket.port)? This exact process will be verified first.").font(.callout); HStack { Spacer(); Button("Cancel") { model.confirmation = nil }; Button("Stop Process", role: .destructive) { model.stopConfirmed() }.keyboardShortcut(.defaultAction) } }.padding(12).background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12)) }
}

private final class PortsPanel: NSPanel { override var canBecomeKey: Bool { true }; override func performClose(_ sender: Any?) { close() }; override func cancelOperation(_ sender: Any?) { performClose(sender) } }

@MainActor final class PortsWindow: NSObject, NSWindowDelegate {
    private static var current: PortsWindow?
    private let model = PortsModel(); private let window: NSWindow; private var escapeMonitor: Any?
    static func showFromLauncher() { let screen = NSApp.keyWindow?.screen ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main; Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); show(on: screen) } }
    private static func show(on screen: NSScreen?) { let controller = current ?? PortsWindow(); current = controller; if let screen { let area = screen.visibleFrame; let size = controller.window.frame.size; controller.window.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)) }; NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true); controller.window.makeKeyAndOrderFront(nil); controller.window.orderFrontRegardless(); Task { @MainActor in try? await Task.sleep(for: .milliseconds(200)); if current === controller { controller.window.makeKeyAndOrderFront(nil) } } }
    private override init() {
        let panel = PortsPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 520), styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.level = .normal
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window = panel
        super.init()
        panel.title = "ports"
        GlassChromeWindow.configure(panel)
        panel.delegate = self
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let flags = event.modifierFlags.intersection([.shift, .option, .control, .command])
            if event.keyCode == 53 {
                if self.model.confirmation != nil { self.model.confirmation = nil }
                else if !self.model.search.isEmpty { self.model.search = "" }
                else { self.window.performClose(nil) }
                return nil
            }
            if self.model.confirmation != nil {
                if event.keyCode == 36 || event.keyCode == 76 { self.model.stopConfirmed(); return nil }
                return event
            }
            if flags.isEmpty {
                switch event.keyCode {
                case 125: self.model.moveSelection(down: true); return nil
                case 126: self.model.moveSelection(down: false); return nil
                case 36, 76:
                    if let socket = self.model.selected, PortsWeb.isLikelyWeb(port: socket.port, processName: socket.processName) { NSWorkspace.shared.open(URL(string: socket.endpoint)!); return nil }
                default: break
                }
            }
            if flags == .command {
                switch event.keyCode {
                case 8: if let socket = self.model.selected { self.model.copy(socket); return nil }
                case 51: self.model.askToStop(); return nil
                case 15: self.model.refresh(); return nil
                default: break
                }
            }
            if flags.isEmpty, !(self.window.firstResponder is NSTextField), !(self.window.firstResponder is NSTextView), let chars = event.characters, !chars.isEmpty, chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) {
                self.model.search.append(chars); self.focusSearch(); return nil
            }
            return event
        }
        if #available(macOS 26.0, *) {
            let hosting = NSHostingController(rootView: PortsView(model: model))
            GlassChromeWindow.size(panel, to: hosting)
        } else {
            panel.center()
        }
    }
    private func focusSearch() {
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        if let field = window.contentView.flatMap(find) { window.makeFirstResponder(field) }
    }
    func windowDidResize(_ notification: Notification) { GlassChromeWindow.invalidateShadow(window) }
    func windowWillClose(_ notification: Notification) { model.cancel(); if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }; Self.current = nil }
}
