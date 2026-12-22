import AppKit
import Darwin
import SwiftUI

// MARK: - Sampling

struct HogProcess: Equatable, Sendable {
    let pid: Int32, uid: uid_t, cpu: Double, path: String
    var memory: Int64
    var startTime = ""
    /// The app macOS holds responsible for an XPC service, such as Docker for its virtual machine.
    var responsiblePath: String?
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

struct HogGroup: Identifiable, Equatable, Sendable {
    let id: String, name: String
    let appPath: String?
    let isProtected: Bool
    let processes: [HogProcess]
    var memory: Int64 { processes.reduce(0) { $0 + $1.memory } }
    var cpu: Double { processes.reduce(0) { $0 + $1.cpu } }
    var detail: String {
        if isProtected { return "Part of macOS" }
        return processes.count == 1 ? "1 process" : "\(processes.count) processes"
    }
}

struct HogsSystem: Equatable, Sendable {
    var used: Int64 = 0, total: Int64 = Int64(ProcessInfo.processInfo.physicalMemory)
    var cpu: Double?
    var pressure = "Normal"
}

enum HogsParser {
    /// pid, uid, %cpu, rss in KB, executable path (which may contain spaces).
    static func parse(_ text: String) -> [HogProcess] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(maxSplits: 4, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 5, let pid = Int32(parts[0]), let uid = uid_t(parts[1]),
                  let cpu = Double(parts[2]), let rss = Int64(parts[3]) else { return nil }
            return HogProcess(pid: pid, uid: uid, cpu: cpu, path: String(parts[4]).trimmingCharacters(in: .whitespaces), memory: rss * 1024)
        }
    }

    static func outermostApp(_ path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    static func isSystemPath(_ path: String) -> Bool {
        if path.hasPrefix("/System/Applications/") { return false }
        if path.hasPrefix("/usr/local/") { return false }
        return ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) } || !path.hasPrefix("/")
    }

    static func group(_ processes: [HogProcess], user: uid_t, launcherPath: String) -> [HogGroup] {
        var buckets: [String: [HogProcess]] = [:]
        for process in processes {
            buckets[groupKey(process), default: []].append(process)
        }
        return buckets.map { key, members in
            let app = key.hasSuffix(".app") ? key : nil
            let name = app.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? members[0].name
            let locked = isSystemPath(key) || key == launcherPath || !members.contains { $0.uid == user }
            return HogGroup(id: key, name: name, appPath: app, isProtected: locked,
                            processes: members.sorted { ($0.memory, $1.pid) > ($1.memory, $0.pid) })
        }
    }

    private static func groupKey(_ process: HogProcess) -> String {
        // Only system helpers are credited to their responsible app. Doing this for everything
        // would file each command-line tool under the terminal that started it.
        if isSystemPath(process.path), let owner = process.responsiblePath.flatMap(outermostApp), !isSystemPath(owner) { return owner }
        return outermostApp(process.path) ?? process.path
    }
}

enum HogsIdentity {
    static func read(_ pid: Int32) -> (start: String, path: String, uid: uid_t)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return ("\(info.pbi_start_tvsec):\(info.pbi_start_tvusec)", path(pid) ?? "", info.pbi_uid)
    }
    static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }
    /// The number Activity Monitor shows. Only readable for the user's own processes.
    static func footprint(_ pid: Int32) -> Int64? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Int64(usage.ri_phys_footprint) : nil
    }
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
    static func responsiblePath(_ pid: Int32) -> String? {
        guard let owner = responsible?(pid), owner > 0, owner != pid else { return nil }
        return path(owner)
    }
}

enum HogsSampler {
    static func processes() async -> [HogProcess]? {
        let result = await ToolCommand.run("/bin/ps", ["-Axo", "pid=,uid=,pcpu=,rss=,comm="], timeout: 5)
        guard result.ok else { return nil }
        return HogsParser.parse(result.text).map { item in
            var process = item
            if let identity = HogsIdentity.read(item.pid) {
                process.startTime = identity.start
                if identity.path.hasPrefix("/") {
                    process = HogProcess(pid: item.pid, uid: item.uid, cpu: item.cpu, path: identity.path, memory: item.memory, startTime: identity.start)
                }
            }
            if let footprint = HogsIdentity.footprint(item.pid) { process.memory = footprint }
            if HogsParser.isSystemPath(process.path) { process.responsiblePath = HogsIdentity.responsiblePath(item.pid) }
            return process
        }
    }

    static func ticks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        return (busy, busy + UInt64(t.2))
    }

    static func memoryUsed() -> Int64 {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pages = Int64(info.internal_page_count) - Int64(info.purgeable_count) + Int64(info.wire_count) + Int64(info.compressor_page_count)
        return pages * Int64(getpagesize())
    }

    static func pressure() -> String {
        var level: Int32 = 1, size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return level >= 4 ? "Critical" : level >= 2 ? "High" : "Normal"
    }
}

// MARK: - Quitting

enum HogsSafety {
    /// Processes that may be signalled: the user's own, not macOS, not Tuna, and still the same process that was listed.
    static func stoppable(_ group: HogGroup) -> [HogProcess] {
        guard !group.isProtected else { return [] }
        return group.processes.filter { process in
            guard process.pid > 1, process.pid != getpid(), process.pid != getppid(), process.uid == getuid(),
                  !process.startTime.isEmpty, !HogsParser.isSystemPath(process.path),
                  let now = HogsIdentity.read(process.pid) else { return false }
            return now.start == process.startTime && now.path == process.path && now.uid == process.uid
        }
    }

    /// Apps get a normal Quit, so they can still ask about unsaved work. Other programs get SIGTERM.
    @MainActor static func quit(_ group: HogGroup) -> Bool {
        guard !group.isProtected else { return false }
        if let appPath = group.appPath {
            let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == appPath && $0.processIdentifier != getpid() }
            if !apps.isEmpty { return apps.map { $0.terminate() }.contains(true) }
        }
        return stoppable(group).map { kill($0.pid, SIGTERM) == 0 }.contains(true)
    }
}

// MARK: - Model

enum HogsSort: String, CaseIterable { case memory = "Memory", cpu = "CPU" }

@MainActor @Observable final class HogsModel {
    var groups: [HogGroup] = []
    var system = HogsSystem()
    var sort = HogsSort.memory
    var selectedID: String?
    var expandedID: String?
    var confirming: HogGroup?
    var message: String?
    let notice = ToolNotice()
    private var live: Task<Void, Never>?
    private var lastTicks: (busy: UInt64, total: UInt64)?

    var sorted: [HogGroup] {
        groups.sorted { a, b in
            let left = sort == .memory ? Double(a.memory) : a.cpu, right = sort == .memory ? Double(b.memory) : b.cpu
            return left == right ? a.name < b.name : left > right
        }.prefix(40).map { $0 }
    }
    var selected: HogGroup? { groups.first { $0.id == selectedID } }

    func start() {
        guard live == nil else { return }
        live = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    func stop() { live?.cancel(); live = nil }

    func sample() async {
        let launcher = Bundle.main.bundlePath
        let next = await Task.detached { () -> ([HogGroup], Int64, String)? in
            guard let processes = await HogsSampler.processes() else { return nil }
            return (HogsParser.group(processes, user: getuid(), launcherPath: launcher), HogsSampler.memoryUsed(), HogsSampler.pressure())
        }.value
        guard !Task.isCancelled else { return }
        guard let next else { message = "Couldn’t read the process list."; return }
        groups = next.0
        system.used = next.1
        system.pressure = next.2
        if let now = HogsSampler.ticks() {
            if let last = lastTicks, now.total > last.total { system.cpu = Double(now.busy - last.busy) / Double(now.total - last.total) }
            lastTicks = now
        }
        if selected == nil { selectedID = sorted.first?.id }
    }

    func handle(_ key: ToolKey) -> Bool {
        if confirming != nil {
            switch key {
            case .enter: confirmQuit()
            case .escape: confirming = nil
            default: break
            }
            return true
        }
        switch key {
        case .up, .down:
            let list = sorted
            if let index = ToolSelection.step(list.firstIndex { $0.id == selectedID }, count: list.count, by: key == .up ? -1 : 1) { selectedID = list[index].id }
        case .right: expandedID = selectedID
        case .left: expandedID = nil
        case .enter, .space: expandedID = expandedID == selectedID ? nil : selectedID
        case .tab: sort = sort == .memory ? .cpu : .memory
        case .commandDelete: askToQuit()
        case .command("r"): Task { await sample() }
        case .command("c"): if let selected { notice.copy("\(selected.name): \(ToolFormat.memory(selected.memory)), \(ToolFormat.percent(selected.cpu)) CPU", label: "Usage") }
        default: return false
        }
        return true
    }

    func askToQuit() {
        guard let selected else { return }
        if selected.isProtected { message = "\(selected.name) is protected, so it can’t be quit here."; return }
        message = nil
        confirming = selected
    }

    func confirmQuit() {
        guard let target = confirming else { return }
        confirming = nil
        guard HogsSafety.quit(target) else { message = "Couldn’t quit \(target.name). It may have already closed."; return }
        message = "Asked \(target.name) to quit…"
        Task {
            for _ in 0..<5 {
                try? await Task.sleep(for: .seconds(1))
                await sample()
                if !groups.contains(where: { $0.id == target.id }) { message = nil; notice.show("Quit", target.name, ToolFormat.memory(target.memory) + " in use before"); return }
            }
            message = "\(target.name) is still open. It may be asking about unsaved work."
        }
    }
}

// MARK: - View

struct HogsView: View {
    @Bindable var model: HogsModel
    var body: some View {
        ToolShell(width: 700, notice: model.notice) {
            ToolHeader(title: "hogs", subtitle: "What’s using your Mac, grouped by app.") {
                Picker("Sort by", selection: $model.sort) { ForEach(HogsSort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 160).help("Press Tab to switch")
            }
            HStack(spacing: 0) {
                stat("Memory used", ToolFormat.memory(model.system.used), "of \(ToolFormat.memory(model.system.total))")
                stat("CPU load", model.system.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", "of \(ProcessInfo.processInfo.activeProcessorCount) cores")
                stat("Memory pressure", model.system.pressure, "", model.system.pressure == "Normal" ? .primary : .orange)
            }
            .padding(.vertical, 13).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 18))
            ToolList(selected: model.selectedID, height: 400) {
                let top = model.sorted.first.map(value) ?? 1
                ForEach(model.sorted) { group in row(group, top: top).id(group.id) }
            }
            .overlay { if model.groups.isEmpty { ProgressView() } }
            Group {
            if let target = model.confirming {
                ToolConfirm(title: "Quit \(target.name)?", detail: confirmDetail(target), action: "Quit", cancel: { model.confirming = nil }, confirm: model.confirmQuit)
            } else {
                HStack {
                    if let message = model.message { Text(message).font(.caption).foregroundStyle(.orange).lineLimit(1) }
                    else { Text("↑↓ select · →← processes · Tab sort · ⌘⌫ quit · Esc close").toolHints() }
                    Spacer()
                    Button("Quit \(model.selected?.name ?? "")", systemImage: "stop.fill") { model.askToQuit() }
                        .buttonStyle(.glassProminent).tint(.red).lineLimit(1).disabled(model.selected?.isProtected ?? true)
                }
            }
            }.frame(height: 56)
        }
    }
    private func value(_ group: HogGroup) -> Double { model.sort == .memory ? Double(group.memory) : group.cpu }
    private func confirmDetail(_ group: HogGroup) -> String {
        group.appPath != nil ? "It quits normally, so it can still ask about unsaved work."
            : group.processes.count == 1 ? "This stops 1 program straight away." : "This stops all \(group.processes.count) running copies straight away."
    }
    private func stat(_ title: String, _ value: String, _ unit: String, _ color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.glassSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(color)
                Text(unit).font(.caption2).foregroundStyle(.glassSecondary)
            }.lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18)
    }
    private func row(_ group: HogGroup, top: Double) -> some View {
        let selected = group.id == model.selectedID
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: group.appPath ?? group.processes[0].path)).resizable().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(group.detail).font(.caption).foregroundStyle(.glassSecondary)
                }.frame(width: 190, alignment: .leading)
                ToolBar(fraction: value(group) / max(top, 0.1), color: group.isProtected ? .gray : model.sort == .memory ? .teal : .orange)
                Text(ToolFormat.memory(group.memory)).fontWeight(model.sort == .memory ? .semibold : .regular).frame(width: 76, alignment: .trailing)
                Text(ToolFormat.percent(group.cpu)).fontWeight(model.sort == .cpu ? .semibold : .regular).frame(width: 60, alignment: .trailing)
                Image(systemName: group.isProtected ? "lock.fill" : "chevron.right").font(.system(size: 10)).foregroundStyle(.glassSecondary).frame(width: 12)
                    .rotationEffect(.degrees(!group.isProtected && model.expandedID == group.id ? 90 : 0))
            }.font(.system(size: 12)).monospacedDigit()
            if model.expandedID == group.id {
                VStack(spacing: 4) {
                    ForEach(group.processes.prefix(8), id: \.pid) { process in
                        HStack { Text(process.name).lineLimit(1).truncationMode(.middle); Text("PID \(String(process.pid))").foregroundStyle(.glassTertiary); Spacer(); Text(ToolFormat.memory(process.memory)); Text(ToolFormat.percent(process.cpu)).frame(width: 60, alignment: .trailing) }
                    }
                    if group.processes.count > 8 { Text("and \(group.processes.count - 8) smaller").frame(maxWidth: .infinity, alignment: .leading) }
                }.font(.caption).foregroundStyle(.glassSecondary).monospacedDigit().padding(.leading, 42).padding(.trailing, 24)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).toolRow(selected: selected)
        .onTapGesture { if selected { model.expandedID = model.expandedID == group.id ? nil : group.id }; model.selectedID = group.id }
    }
}

@MainActor enum HogsWindow {
    private static var current: ToolWindow?
    private static var model: HogsModel?
    static func showFromLauncher() {
        let screen = ToolWindow.launcherScreen
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if current == nil {
                let fresh = HogsModel()
                model = fresh
                current = ToolWindow(title: "hogs", content: HogsView(model: fresh), onKey: { fresh.handle($0) }, onClose: { fresh.stop(); current = nil; model = nil })
            }
            current?.show(on: screen)
            model?.start()
        }
    }
}
