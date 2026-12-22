import AppKit
import SwiftUI

// Shared plumbing for the hogs, storage, devices and media windows.

// MARK: - Running command-line tools

struct ToolOutput: Sendable {
    var status: Int32 = -1
    var data = Data()
    var errorText = ""
    var timedOut = false
    var text: String { String(decoding: data, as: UTF8.self) }
    var ok: Bool { status == 0 && !timedOut }
}

/// One child process. Output is drained on background threads so a chatty tool can never block.
final class ToolProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false, started = false, timedOut = false

    func cancel() {
        lock.lock(); cancelled = true; let running = started; lock.unlock()
        if running { stop() }
    }

    private func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in if process.isRunning { kill(pid, SIGKILL) } }
    }

    func run(_ path: String, _ arguments: [String], timeout: TimeInterval?,
             onErrorLine: (@Sendable (String) -> Void)? = nil, onLine: (@Sendable (String) -> Void)? = nil) async -> ToolOutput {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: self.runBlocking(path, arguments, timeout: timeout, onErrorLine: onErrorLine, onLine: onLine))
                }
            }
        } onCancel: { self.cancel() }
    }

    private func runBlocking(_ path: String, _ arguments: [String], timeout: TimeInterval?,
                             onErrorLine: (@Sendable (String) -> Void)?, onLine: (@Sendable (String) -> Void)?) -> ToolOutput {
        let out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        lock.lock()
        if cancelled { lock.unlock(); return ToolOutput() }
        do { try process.run(); started = true } catch {
            lock.unlock()
            return ToolOutput(errorText: error.localizedDescription)
        }
        lock.unlock()
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, self.process.isRunning else { return }
                self.lock.lock(); self.timedOut = true; self.lock.unlock()
                self.stop()
            }
        }
        var errorData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errorData = Self.read(err.fileHandleForReading, capture: true, onLine: onErrorLine)
            group.leave()
        }
        let data = Self.read(out.fileHandleForReading, capture: onLine == nil, onLine: onLine)
        process.waitUntilExit()
        group.wait()
        lock.lock(); let didTimeOut = timedOut; lock.unlock()
        return ToolOutput(status: process.terminationStatus, data: data, errorText: String(decoding: errorData, as: UTF8.self), timedOut: didTimeOut)
    }

    private static func read(_ handle: FileHandle, capture: Bool, onLine: (@Sendable (String) -> Void)?) -> Data {
        guard let onLine else { return handle.readDataToEndOfFile() }
        var data = Data(), pending = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if capture { data.append(chunk) }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 10) {
                onLine(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                pending = Data(pending[pending.index(after: newline)...])
            }
        }
        if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
        return data
    }
}

enum ToolCommand {
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 10) async -> ToolOutput {
        await ToolProcess().run(path, arguments, timeout: timeout)
    }
    /// Tuna has a minimal PATH, so look where Homebrew and Docker install.
    static func find(_ name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/", "/usr/local/bin/", home + "/.docker/bin/"].map { $0 + name }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

enum ToolFormat {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(0, value))
    }
}

extension ToolFormat {
    /// Memory is counted in 1024s, as Activity Monitor and Apple's "36 GB" do.
    static func memory(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .memory) }
    static func percent(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + "%" }
}

enum ToolSelection {
    static func step(_ current: Int?, count: Int, by delta: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return delta > 0 ? 0 : count - 1 }
        return min(max(current + delta, 0), count - 1)
    }
}

// MARK: - Keyboard

enum ToolKey: Hashable {
    case up, down, left, right, enter, space, tab, escape, commandDelete
    case command(Character), character(Character), other

    init(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .control, .command])
        if flags == .command {
            if event.keyCode == 51 { self = .commandDelete; return }
            if let key = event.charactersIgnoringModifiers?.lowercased().first { self = .command(key); return }
        }
        if flags == .shift, event.keyCode == 48 { self = .tab; return }
        guard flags.isEmpty else { self = .other; return }
        switch event.keyCode {
        case 126: self = .up
        case 125: self = .down
        case 123: self = .left
        case 124: self = .right
        case 36, 76: self = .enter
        case 49: self = .space
        case 48: self = .tab
        case 53: self = .escape
        default: self = event.charactersIgnoringModifiers?.lowercased().first.map { .character($0) } ?? .other
        }
    }
}

// MARK: - Window

final class ToolPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func performClose(_ sender: Any?) { close() }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// A borderless glass panel. `onKey` returns true when it used the key; an unused Escape closes the window.
@MainActor final class ToolWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private var monitor: Any?
    private let onClose: () -> Void

    static var launcherScreen: NSScreen? {
        NSApp.keyWindow?.screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    init<Content: View>(title: String, content: Content, onKey: @escaping (ToolKey) -> Bool, onClose: @escaping () -> Void) {
        let panel = ToolPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
                              styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        window = panel
        self.onClose = onClose
        super.init()
        panel.title = title
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        GlassChromeWindow.configure(panel)
        panel.delegate = self
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let key = ToolKey(event)
            if onKey(key) { return nil }
            if key == .escape { self.window.performClose(nil); return nil }
            return event
        }
        GlassChromeWindow.size(panel, to: NSHostingController(rootView: content))
    }

    func show(on screen: NSScreen?) {
        if let area = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowDidResize(_ notification: Notification) { GlassChromeWindow.invalidateShadow(window) }
    func windowWillClose(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        onClose()
    }
}

// MARK: - Shared views

@MainActor @Observable final class ToolNotice {
    var current: GlassNotice?
    private var task: Task<Void, Never>?
    func show(_ title: String, _ label: String, _ value: String, success: Bool = true) {
        current = GlassNotice(title: title, label: label, value: value, isSuccess: success)
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            if !Task.isCancelled { self?.current = nil }
        }
    }
    func copy(_ value: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        show("Copied", label, value)
    }
}

struct ToolHeader<Trailing: View>: View {
    let title: String, subtitle: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(subtitle).font(.caption).foregroundStyle(.glassSecondary).lineLimit(1)
            }
            Spacer()
            trailing
        }
    }
}

struct ToolShell<Content: View>: View {
    let width: CGFloat
    let notice: ToolNotice
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GlassChrome {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 22)
        }
        .frame(width: width)
        .overlay {
            if let current = notice.current {
                GlassNoticeView(notice: current).id(current.id)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.78), value: notice.current)
    }
}

struct ToolBar: View {
    let fraction: Double, color: Color
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.12))
                Capsule().fill(color).frame(width: proxy.size.width * min(max(fraction.isFinite ? fraction : 0, 0), 1))
            }
        }
        .frame(height: 6).accessibilityHidden(true)
    }
}

struct ToolConfirm: View {
    let title: String, detail: String, action: String
    let cancel: () -> Void, confirm: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.caption).foregroundStyle(.glassSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Cancel", action: cancel).buttonStyle(.glass)
            Button(action, action: confirm).buttonStyle(.glassProminent).tint(.red)
        }
        .padding(12).background(.red.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
    }
}

extension View {
    func toolRow(selected: Bool, radius: CGFloat = 13) -> some View {
        background(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(selected ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    func toolHints() -> some View { font(.caption2).foregroundStyle(.glassTertiary).lineLimit(1) }
}

/// Keeps the keyboard selection visible in a scrolling list.
struct ToolList<ID: Hashable, Content: View>: View {
    let selected: ID?
    let height: CGFloat
    @ViewBuilder var content: Content
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { LazyVStack(spacing: 6) { content }.padding(1) }
                .frame(height: height)
                .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }
}
