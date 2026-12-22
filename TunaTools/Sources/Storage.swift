import AppKit
import Darwin
import SwiftUI

// MARK: - Drives

struct Drive: Identifiable, Equatable, Sendable {
    let path: String, name: String, format: String
    let total: Int64, free: Int64
    let isNetwork: Bool, isReadOnly: Bool
    var id: String { path }
    var isStartup: Bool { path == "/" }
    var usedFraction: Double { total > 0 ? 1 - Double(free) / Double(total) : 0 }
    var kind: String { isStartup ? "This Mac, \(format)" : isNetwork ? "Network share" : "\(format)\(isReadOnly ? ", read only" : "")" }
}

enum DriveList {
    /// Uses cached mount information, so a network share that has gone away can't hang the window.
    static func read() -> [Drive] {
        var pointer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&pointer, MNT_NOWAIT)
        guard count > 0, let pointer else { return [] }
        defer { free(pointer) }
        return (0..<Int(count)).compactMap { index -> Drive? in
            var entry = pointer[index]
            let path = text(&entry.f_mntonname), flags = entry.f_flags
            guard path == "/" || (path.hasPrefix("/Volumes/") && flags & UInt32(MNT_DONTBROWSE) == 0) else { return nil }
            let type = text(&entry.f_fstypename), block = Int64(entry.f_bsize)
            let name = path == "/" ? ((try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "This Mac") : (path as NSString).lastPathComponent
            let formats = ["apfs": "APFS", "exfat": "exFAT", "hfs": "Mac OS Extended", "msdos": "FAT", "ntfs": "NTFS"]
            return Drive(path: path, name: name, format: formats[type] ?? type.uppercased(), total: Int64(entry.f_blocks) * block, free: Int64(entry.f_bavail) * block,
                         isNetwork: flags & UInt32(MNT_LOCAL) == 0, isReadOnly: path != "/" && flags & UInt32(MNT_RDONLY) != 0)
        }.sorted { ($0.isStartup ? 0 : $0.isNetwork ? 2 : 1, $0.name) < ($1.isStartup ? 0 : $1.isNetwork ? 2 : 1, $1.name) }
    }
    private static func text<T>(_ tuple: inout T) -> String {
        withUnsafePointer(to: &tuple) { $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
    }
}

struct DriveSpeed: Equatable, Sendable { let write: Double, read: Double }

enum DriveSpeedError: LocalizedError {
    case noSpace, cannotWrite(String), failed
    var errorDescription: String? {
        switch self {
        case .noSpace: "There isn’t enough free space for a speed test."
        case .cannotWrite(let reason): "Couldn’t write to this drive: \(reason)"
        case .failed: "The speed test stopped early. The drive may have been disconnected."
        }
    }
}

enum DriveSpeedTest {
    static let formats: [(name: String, rate: Double)] = [
        ("ProRes 422 HQ, UHD 25p", 92), ("ProRes 4444 XQ, UHD 25p", 207), ("ARRIRAW 4.5K, 25p", 516), ("ARRIRAW 4.5K, 50p", 1033)
    ]

    /// Writes one hidden temporary file, reads it back without the cache, then always removes it.
    static func run(in folder: String, free: Int64, seconds: Double = 4, limit: Int64 = 4_000_000_000, progress: @escaping @Sendable (Double) -> Void) async throws -> DriveSpeed {
        let job = Task.detached(priority: .userInitiated) { () throws -> DriveSpeed in
            let cap = min(limit, free / 10), chunk = 8 << 20
            guard cap >= Int64(chunk) * 4 else { throw DriveSpeedError.noSpace }
            let path = folder + "/.tunatools-speedtest-" + UUID().uuidString
            let file = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
            guard file >= 0 else { throw DriveSpeedError.cannotWrite(String(cString: strerror(errno))) }
            defer { close(file); unlink(path) }
            _ = fcntl(file, F_NOCACHE, 1)
            var memory: UnsafeMutableRawPointer?
            guard posix_memalign(&memory, 16384, chunk) == 0, let memory else { throw DriveSpeedError.failed }
            defer { Darwin.free(memory) }
            arc4random_buf(memory, chunk)
            func pass(_ base: Double, _ size: Int64, _ body: () -> Int) throws -> (Int64, Double) {
                let start = ContinuousClock.now
                var done: Int64 = 0, elapsed = 0.0
                while done < size, elapsed < seconds {
                    try Task.checkCancellation()
                    let count = body()
                    if count < 0, errno == ENOSPC { throw DriveSpeedError.noSpace }
                    guard count == chunk else { throw DriveSpeedError.failed }
                    done += Int64(count)
                    elapsed = (ContinuousClock.now - start) / .seconds(1)
                    progress(base + max(Double(done) / Double(size), elapsed / seconds) / 2)
                }
                return (done, elapsed)
            }
            let start = ContinuousClock.now
            let (written, _) = try pass(0, cap / Int64(chunk) * Int64(chunk)) { Darwin.write(file, memory, chunk) }
            if fcntl(file, F_FULLFSYNC) != 0 { fsync(file) }
            let writeTime = (ContinuousClock.now - start) / .seconds(1)
            lseek(file, 0, SEEK_SET)
            let (readBytes, readTime) = try pass(0.5, written) { Darwin.read(file, memory, chunk) }
            return DriveSpeed(write: Double(written) / writeTime / 1e6, read: Double(readBytes) / readTime / 1e6)
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
}

struct DriveBlocker: Equatable, Sendable { let name: String, files: Int }

enum DriveBlockers {
    static func parse(_ text: String) -> [DriveBlocker] {
        var counts: [String: Int] = [:], name = ""
        for line in text.split(whereSeparator: \.isNewline) {
            if line.first == "c" { name = String(line.dropFirst()) }
            if line.first == "n", !name.isEmpty { counts[name, default: 0] += 1 }
        }
        return counts.map { DriveBlocker(name: $0.key, files: $0.value) }.sorted { ($0.files, $1.name) > ($1.files, $0.name) }
    }
    static func read(_ drive: Drive) async -> [DriveBlocker] {
        // +c 0 keeps full program names; lsof escapes spaces as \x20.
        let result = await ToolCommand.run("/usr/sbin/lsof", ["-nPw", "+c", "0", "-F", "pcn", "+f", "--", drive.path], timeout: 8)
        return parse(result.text.replacingOccurrences(of: "\\x20", with: " "))
    }
}

// MARK: - Model

enum StorageTab: String, CaseIterable { case drives = "Drives", cleanup = "Cleanup" }

@MainActor @Observable final class StorageModel {
    var tab: StorageTab { didSet { if tab != oldValue { tabChanged() } } }
    var drives: [Drive] = []
    var selectedID: String?
    var speeds: [String: DriveSpeed] = [:]
    var blockers: [String: [DriveBlocker]] = [:]
    var testing: String?
    var ejecting: String?
    var progress = 0.0
    var message: String?
    let notice = ToolNotice()
    let cleanup: CleanupModel
    private var test: Task<Void, Never>?
    private var live: Task<Void, Never>?

    init(tab: StorageTab = .drives, cleanup: CleanupModel? = nil) {
        self.tab = tab
        self.cleanup = cleanup ?? CleanupModel(notice: notice)
    }
    var selected: Drive? { drives.first { $0.id == selectedID } }
    var startupFree: Int64 { drives.first { $0.isStartup }?.free ?? 0 }

    func start() {
        guard live == nil else { return }
        live = Task { [weak self] in
            while !Task.isCancelled { await self?.reload(); try? await Task.sleep(for: .seconds(4)) }
        }
        tabChanged()
    }
    func stop() { live?.cancel(); live = nil; test?.cancel(); cleanup.cancel() }
    private func tabChanged() { message = nil; if tab == .cleanup { cleanup.startIfNeeded() } }

    func reload() async {
        drives = await Task.detached { DriveList.read() }.value
        if selected == nil { selectedID = (drives.first { !$0.isStartup && !$0.isNetwork } ?? drives.first)?.id }
        if tab == .drives, let drive = selected, !drive.isStartup, !drive.isNetwork, testing == nil {
            let found = await DriveBlockers.read(drive)
            blockers[drive.id] = found
        }
    }

    func handle(_ key: ToolKey) -> Bool {
        if key == .tab { tab = tab == .drives ? .cleanup : .drives; cleanup.confirming = false; return true }
        if tab == .cleanup { return cleanup.handle(key) }
        switch key {
        case .up, .down:
            if let index = ToolSelection.step(drives.firstIndex { $0.id == selectedID }, count: drives.count, by: key == .up ? -1 : 1) { selectedID = drives[index].id; message = nil }
        case .enter, .character("t"): toggleTest()
        case .escape where testing != nil: test?.cancel()
        case .command("e"): eject()
        case .command("o"): showInFinder()
        case .command("r"): Task { await reload() }
        case .command("c"): if let selected { notice.copy(summary(selected), label: selected.name) }
        default: return false
        }
        return true
    }

    private func summary(_ drive: Drive) -> String {
        let speed = speeds[drive.id].map { ", write \(Int($0.write)) MB/s, read \(Int($0.read)) MB/s" } ?? ""
        return "\(drive.name): \(drive.kind), \(ToolFormat.bytes(drive.free)) free of \(ToolFormat.bytes(drive.total))\(speed)"
    }
    func showInFinder() { if let selected { NSWorkspace.shared.open(URL(fileURLWithPath: selected.path)) } }

    func toggleTest() {
        if testing != nil { test?.cancel(); return }
        guard let drive = selected else { return }
        guard !drive.isReadOnly else { message = "\(drive.name) is read only, so it can’t be speed tested."; return }
        message = nil; testing = drive.id; progress = 0
        let folder = drive.isStartup ? NSTemporaryDirectory() : drive.path
        test = Task {
            do {
                speeds[drive.id] = try await DriveSpeedTest.run(in: folder, free: drive.free) { value in Task { @MainActor in self.progress = value } }
            } catch is CancellationError { message = "Speed test stopped." }
            catch { message = error.localizedDescription }
            testing = nil
        }
    }

    func eject() {
        guard let drive = selected, ejecting == nil else { return }
        guard !drive.isStartup else { message = "You can’t eject the drive macOS is running from."; return }
        guard testing == nil else { message = "Stop the speed test first."; return }
        ejecting = drive.id; message = nil
        Task {
            do {
                try await FileManager.default.unmountVolume(at: URL(fileURLWithPath: drive.path), options: drive.isNetwork ? [.withoutUI] : [.allPartitionsAndEjectDisk, .withoutUI])
                speeds[drive.id] = nil
                notice.show("Ejected", drive.name, "Safe to disconnect")
            } catch {
                let pid = (error as NSError).userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? Int32
                let name = pid.flatMap { HogsIdentity.path($0) }.map { HogsParser.outermostApp($0).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? ($0 as NSString).lastPathComponent }
                message = name.map { "\($0) is still using \(drive.name), so it wasn’t ejected." } ?? "Couldn’t eject \(drive.name): \(error.localizedDescription)"
            }
            ejecting = nil
            await reload()
        }
    }
}

// MARK: - View

struct StorageView: View {
    @Bindable var model: StorageModel
    var body: some View {
        ToolShell(width: 700, notice: model.notice) {
            ToolHeader(title: "storage", subtitle: model.tab == .drives ? "Connected drives, and how fast they are." : "Developer files that can be rebuilt.") {
                Picker("View", selection: $model.tab) { ForEach(StorageTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 170).help("Press Tab to switch")
                Button { if model.tab == .drives { Task { await model.reload() } } else { model.cleanup.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.glass).help("Refresh (⌘R)").accessibilityLabel("Refresh")
            }
            VStack(alignment: .leading, spacing: 14) {
                if model.tab == .drives { drives } else { CleanupView(model: model.cleanup, freeSpace: model.startupFree) }
            }.frame(height: 546, alignment: .top)
        }
    }

    @ViewBuilder private var drives: some View {
        ToolList(selected: model.selectedID, height: 502) { ForEach(model.drives) { row($0).id($0.id) } }
        HStack(spacing: 8) {
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2) }
            else { Text("Tab cleanup · ↑↓ select · T speed test · ⌘E eject · ⌘O open").toolHints() }
            Spacer()
            if model.ejecting != nil { ProgressView().controlSize(.small) }
            Button("Eject", systemImage: "eject.fill") { model.eject() }.buttonStyle(.glass).disabled(model.selected?.isStartup ?? true || model.ejecting != nil)
            Button(model.testing != nil ? "Stop" : "Test speed", systemImage: model.testing != nil ? "stop.fill" : "gauge.with.needle") { model.toggleTest() }
                .buttonStyle(.glassProminent).tint(model.testing != nil ? .gray : .teal).disabled(model.selected == nil)
        }.frame(height: 30)
    }

    private func row(_ drive: Drive) -> some View {
        let selected = drive.id == model.selectedID
        let color: Color = drive.usedFraction > 0.9 ? .orange : .teal
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: drive.isStartup ? "internaldrive" : drive.isNetwork ? "externaldrive.connected.to.line.below" : "externaldrive").font(.system(size: 20)).foregroundStyle(color).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: drive.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(drive.kind).font(.caption).foregroundStyle(.glassSecondary)
                }.frame(width: 180, alignment: .leading)
                ToolBar(fraction: drive.usedFraction, color: color)
                Text("\(ToolFormat.bytes(drive.free)) free of \(ToolFormat.bytes(drive.total))").font(.caption).monospacedDigit().foregroundStyle(.glassSecondary).frame(width: 170, alignment: .trailing)
            }
            if selected { details(drive) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).toolRow(selected: selected, radius: 16)
        .onTapGesture { model.selectedID = drive.id; model.message = nil }
    }

    @ViewBuilder private func details(_ drive: Drive) -> some View {
        if model.testing == drive.id {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.progress < 0.5 ? "Writing a temporary file…" : "Reading it back…").font(.caption).foregroundStyle(.glassSecondary)
                ProgressView(value: min(model.progress, 1)).tint(.teal)
            }
        } else if let speed = model.speeds[drive.id] {
            HStack(spacing: 26) {
                VStack(alignment: .leading, spacing: 10) { number("Write", speed.write, .orange); number("Read", speed.read, .teal) }.frame(width: 130, alignment: .leading)
                VStack(alignment: .leading, spacing: 9) {
                    Text("Can it record this?").font(.system(size: 12, weight: .semibold))
                    ForEach(DriveSpeedTest.formats, id: \.name) { format in
                        let ok = speed.write > format.rate * 1.2
                        HStack(spacing: 10) {
                            Text(format.name).frame(width: 170, alignment: .leading)
                            ToolBar(fraction: format.rate / max(speed.write, 1), color: ok ? .teal : .orange)
                            Text("\(Int(format.rate)) MB/s").foregroundStyle(.glassSecondary).frame(width: 66, alignment: .trailing)
                            Text(ok ? "Fine" : speed.write > format.rate ? "Tight" : "Too slow").fontWeight(.semibold).foregroundStyle(ok ? .teal : .orange).frame(width: 58, alignment: .leading)
                        }.font(.system(size: 11)).monospacedDigit()
                    }
                }
            }
        }
        if let blockers = model.blockers[drive.id], !blockers.isEmpty {
            Label("In use by \(blockers.prefix(3).map { "\($0.name) (\($0.files) \($0.files == 1 ? "file" : "files"))" }.joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).padding(9).frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
        }
    }
    private func number(_ title: String, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 4) { Text("\(Int(value))").font(.system(size: 28, weight: .medium, design: .rounded)).monospacedDigit(); Text("MB/s").font(.caption2).foregroundStyle(.glassSecondary) }
        }
    }
}

@MainActor enum StorageWindow {
    private static var current: ToolWindow?
    private static var model: StorageModel?
    static func showFromLauncher(_ tab: StorageTab = .drives) {
        let screen = ToolWindow.launcherScreen
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if current == nil {
                let fresh = model ?? StorageModel(tab: tab)
                model = fresh
                // A clean-up that is still deleting keeps its model, so reopening shows its progress.
                current = ToolWindow(title: "storage", content: StorageView(model: fresh), onKey: { fresh.handle($0) },
                                     onClose: { fresh.stop(); current = nil; if !fresh.cleanup.isDeleting { model = nil } })
            }
            model?.tab = tab
            current?.show(on: screen)
            model?.start()
        }
    }
}
