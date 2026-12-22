import AppKit
import Darwin
import SwiftUI

// MARK: - What may be deleted

enum CleanCategory: String, CaseIterable, Sendable {
    case deviceSupport, docker, swiftBuild, nodeModules, packageCaches, derivedData
    var title: String {
        switch self {
        case .deviceSupport: "Device support"
        case .docker: "Docker"
        case .swiftBuild: "Swift build folders"
        case .nodeModules: "node_modules"
        case .packageCaches: "Package downloads"
        case .derivedData: "DerivedData"
        }
    }
    var cost: String {
        switch self {
        case .deviceSupport: "Xcode copies it again when you connect a device"
        case .docker: "Unused images and build cache. Images you built yourself need rebuilding"
        case .swiftBuild: "The next build is slower"
        case .nodeModules: "Reinstall before you next run the project"
        case .packageCaches: "npm, Bun and Homebrew download again when needed"
        case .derivedData: "Xcode rebuilds it on the next build"
        }
    }
    var needsXcodeClosed: Bool { self == .deviceSupport || self == .derivedData }
}

struct CleanItem: Identifiable, Equatable, Sendable {
    let id: String, category: CleanCategory, title: String
    /// Nil for Docker, which is cleaned with its own prune commands.
    let path: String?
    var bytes: Int64?
}

enum CleanupError: LocalizedError {
    case notAllowed(String), docker(String)
    var errorDescription: String? {
        switch self {
        case .notAllowed(let name): "\(name) changed or isn’t safe to delete, so it was left alone."
        case .docker(let text): "Docker: \(text)"
        }
    }
}

/// The only paths Cleanup can ever delete. Checked when scanning and again immediately before deleting.
struct CleanupRules: Sendable {
    let home: String, codeRoot: String
    static var live: CleanupRules {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return CleanupRules(home: home, codeRoot: home + "/Documents/code")
    }

    private var xcode: String { home + "/Library/Developer/Xcode" }
    private var deviceRoots: [String] { ["iOS", "watchOS", "tvOS", "visionOS"].map { "\(xcode)/\($0) DeviceSupport" } }
    private var caches: [String] { [home + "/.npm/_cacache", home + "/.bun/install/cache", home + "/Library/Caches/Homebrew/downloads"] }

    /// A real folder, with no symbolic link anywhere below the home folder.
    static func isPlainDirectory(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              let real = realpath(path, nil) else { return false }
        defer { free(real) }
        return String(cString: real) == path
    }

    func allows(_ path: String, _ category: CleanCategory) async -> Bool {
        guard path.hasPrefix(home + "/"), !path.contains("/../"), Self.isPlainDirectory(path) else { return false }
        let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        switch category {
        case .docker: return false
        case .derivedData: return parent == xcode + "/DerivedData"
        case .deviceSupport: return deviceRoots.contains(parent)
        case .packageCaches: return caches.contains(path)
        case .nodeModules:
            guard name == "node_modules", path.hasPrefix(codeRoot + "/"), exists(parent + "/package.json") else { return false }
            return await !hasTrackedFiles(parent, name)
        case .swiftBuild:
            guard name == ".build", path.hasPrefix(codeRoot + "/") else { return false }
            if await hasTrackedFiles(parent, name) { return false }
            if exists(parent + "/Package.swift") { return true }
            return await git(parent, ["check-ignore", "-q", "--", name]).status == 0
        }
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    private func git(_ directory: String, _ arguments: [String]) async -> ToolOutput {
        await ToolCommand.run("/usr/bin/git", ["-c", "core.fsmonitor=false", "-C", directory] + arguments, timeout: 15)
    }
    /// Files committed to git are the user's work, so any folder containing some is off limits. A git failure counts as tracked.
    private func hasTrackedFiles(_ parent: String, _ name: String) async -> Bool {
        let inside = await git(parent, ["rev-parse", "--is-inside-work-tree"])
        if inside.status == 128, inside.errorText.contains("not a git repository") { return false }
        let listed = await git(parent, ["ls-files", "--", name])
        return !listed.ok || !listed.data.isEmpty
    }

    func candidates(_ category: CleanCategory) async -> [CleanItem] {
        let paths: [String]
        switch category {
        case .docker: return []
        case .derivedData: paths = children(xcode + "/DerivedData")
        case .deviceSupport: paths = deviceRoots.flatMap(children)
        case .packageCaches: paths = caches
        case .nodeModules: paths = find("node_modules")
        case .swiftBuild: paths = find(".build")
        }
        return await withTaskGroup(of: CleanItem?.self) { group in
            for path in paths {
                group.addTask { await allows(path, category) ? CleanItem(id: path, category: category, title: title(path, category), path: path) : nil }
            }
            return await group.reduce(into: []) { if let item = $1 { $0.append(item) } }
        }
    }

    private func title(_ path: String, _ category: CleanCategory) -> String {
        switch category {
        case .nodeModules, .swiftBuild: String((path as NSString).deletingLastPathComponent.dropFirst(codeRoot.count + 1)).replacingOccurrences(of: "projects/", with: "", options: .anchored)
        case .packageCaches: path.contains("/.npm/") ? "npm" : path.contains("/.bun/") ? "Bun" : "Homebrew"
        case .derivedData:
            // "Towl-abcdefghijklmnopqrstuvwxyz12" reads better without Xcode's hash.
            (path as NSString).lastPathComponent.replacingOccurrences(of: "-[a-z]{28}$", with: "", options: .regularExpression)
        default: (path as NSString).lastPathComponent
        }
    }
    private func children(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }.map { path + "/" + $0 }
    }
    private func find(_ name: String) -> [String] {
        var found: [String] = [], queue = [(codeRoot, 0)]
        let skipped: Set<String> = ["node_modules", ".build", ".git", "DerivedData", "Pods", ".venv", "target"]
        while let (folder, depth) = queue.popLast() {
            for child in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = folder + "/" + child
                if child == name { found.append(path); continue }
                guard depth < 6, !skipped.contains(child) else { continue }
                var info = stat()
                if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { queue.append((path, depth + 1)) }
            }
        }
        return found
    }

    func delete(_ item: CleanItem) async throws {
        guard let path = item.path, await allows(path, item.category) else { throw CleanupError.notAllowed(item.title) }
        try await Task.detached { try FileManager.default.removeItem(atPath: path) }.value
    }
}

enum CleanupDocker {
    /// Parses `docker system df --format '{{json .}}'`, counting only unused images and build cache.
    static func reclaimable(_ text: String) -> Int64? {
        var total: Int64?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = row["Type"] as? String, type == "Images" || type == "Build Cache",
                  let value = (row["Reclaimable"] as? String)?.split(separator: " ").first, let bytes = size(String(value)) else { continue }
            total = (total ?? 0) + bytes
        }
        return total
    }
    static func size(_ text: String) -> Int64? {
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (suffix, scale) in units where text.hasSuffix(suffix) { return Double(text.dropLast(suffix.count)).map { Int64($0 * scale) } }
        return nil
    }
    static func scan() async -> CleanItem? {
        guard let docker = ToolCommand.find("docker") else { return nil }
        let result = await ToolCommand.run(docker, ["system", "df", "--format", "{{json .}}"], timeout: 30)
        guard result.ok, let bytes = reclaimable(result.text), bytes > 0 else { return nil }
        return CleanItem(id: "docker", category: .docker, title: "Unused images and build cache", path: nil, bytes: bytes)
    }
    /// Never passes --volumes: those can hold databases.
    static func clean() async throws {
        guard let docker = ToolCommand.find("docker") else { throw CleanupError.docker("not installed") }
        for arguments in [["image", "prune", "--all", "--force"], ["builder", "prune", "--force"]] {
            let result = await ToolCommand.run(docker, arguments, timeout: 900)
            guard result.ok else { throw CleanupError.docker(result.errorText.split(whereSeparator: \.isNewline).first.map(String.init) ?? "the clean-up didn’t finish") }
        }
    }
}

// MARK: - Model

enum CleanTick { case none, some, all }
enum CleanRow: Identifiable, Equatable {
    case category(CleanCategory), item(CleanItem)
    var id: String { switch self { case .category(let c): "category-" + c.rawValue; case .item(let i): i.id } }
}

@MainActor @Observable final class CleanupModel {
    var items: [CleanItem] = []
    var ticked = Set<String>()
    var expanded = Set<CleanCategory>()
    var selectedID: String?
    var isScanning = false
    var isDeleting = false
    var confirming = false
    var message: String?
    let notice: ToolNotice
    private let rules: CleanupRules
    private let includeDocker: Bool
    private var scan: Task<Void, Never>?
    private var hasScanned = false

    init(notice: ToolNotice, rules: CleanupRules = .live, includeDocker: Bool = true) { self.notice = notice; self.rules = rules; self.includeDocker = includeDocker }

    func items(_ category: CleanCategory) -> [CleanItem] { items.filter { $0.category == category }.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) } }
    func bytes(_ category: CleanCategory) -> Int64 { items(category).reduce(0) { $0 + ($1.bytes ?? 0) } }
    var categories: [CleanCategory] {
        CleanCategory.allCases.filter { c in items.contains { $0.category == c } }.sorted { bytes($0) > bytes($1) }
    }
    var rows: [CleanRow] {
        categories.flatMap { category in [CleanRow.category(category)] + (expanded.contains(category) ? items(category).map(CleanRow.item) : []) }
    }
    var tickedItems: [CleanItem] { items.filter { ticked.contains($0.id) } }
    var tickedBytes: Int64 { tickedItems.reduce(0) { $0 + ($1.bytes ?? 0) } }
    func tick(_ category: CleanCategory) -> CleanTick {
        let all = items(category), on = all.filter { ticked.contains($0.id) }.count
        return on == 0 ? .none : on == all.count ? .all : .some
    }

    func startIfNeeded() { if !hasScanned { refresh() } }
    func cancel() { if !isDeleting { scan?.cancel() } }

    func refresh() {
        guard !isDeleting else { return }
        scan?.cancel()
        hasScanned = true
        isScanning = true
        items = []
        let rules = rules, includeDocker = includeDocker
        scan = Task { [weak self] in
            await withTaskGroup(of: [CleanItem].self) { group in
                for category in CleanCategory.allCases where category != .docker { group.addTask { await rules.candidates(category) } }
                if includeDocker { group.addTask { await CleanupDocker.scan().map { [$0] } ?? [] } }
                for await found in group { guard !Task.isCancelled else { return }; self?.items += found }
            }
            guard !Task.isCancelled, let self else { return }
            ticked.formIntersection(items.map(\.id))
            await measure()
            guard !Task.isCancelled else { return }
            items.removeAll { $0.bytes == 0 }
            ticked.formIntersection(items.map(\.id))
            isScanning = false
            if !rows.contains(where: { $0.id == self.selectedID }) { selectedID = rows.first?.id }
        }
    }

    private func measure() async {
        await withTaskGroup(of: (String, Int64?).self) { group in
            var waiting = items.filter { $0.bytes == nil }[...]
            func next() {
                guard let item = waiting.popFirst(), let path = item.path else { return }
                group.addTask {
                    let result = await ToolCommand.run("/usr/bin/du", ["-skxP", path], timeout: 180)
                    return (item.id, result.text.split(separator: "\t").first.flatMap { Int64($0) }.map { $0 * 1024 })
                }
            }
            for _ in 0..<6 { next() }
            for await (id, bytes) in group {
                if Task.isCancelled { group.cancelAll(); return }
                if let index = items.firstIndex(where: { $0.id == id }) { items[index].bytes = bytes }
                next()
            }
        }
    }

    func toggle(_ row: CleanRow) {
        guard !isDeleting else { return }
        confirming = false; message = nil
        switch row {
        case .item(let item): ticked.formSymmetricDifference([item.id])
        case .category(let category):
            let ids = items(category).map(\.id)
            if tick(category) == .all { ticked.subtract(ids) } else { ticked.formUnion(ids) }
        }
    }

    func handle(_ key: ToolKey) -> Bool {
        if confirming {
            if key == .enter { deleteTicked() } else if key == .escape { confirming = false }
            return true
        }
        let rows = rows, index = rows.firstIndex { $0.id == selectedID }
        switch key {
        case .up, .down: if let next = ToolSelection.step(index, count: rows.count, by: key == .up ? -1 : 1) { selectedID = rows[next].id }
        case .space, .enter: if let index { toggle(rows[index]) }
        case .right: if let index, case .category(let c) = rows[index], items(c).count > 1 { expanded.insert(c) }
        case .left:
            guard let index else { return true }
            switch rows[index] {
            case .category(let c): expanded.remove(c)
            case .item(let item): expanded.remove(item.category); selectedID = CleanRow.category(item.category).id
            }
        case .command("a"): ticked = ticked.count == items.count ? [] : Set(items.map(\.id))
        case .command("r"): refresh()
        case .commandDelete: review()
        default: return false
        }
        return true
    }

    func review() {
        guard !isScanning, !isDeleting else { message = isScanning ? "Wait for the scan to finish first." : nil; return }
        guard !ticked.isEmpty else { message = "Nothing is ticked yet."; return }
        if tickedItems.contains(where: { $0.category.needsXcodeClosed }), !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dt.Xcode").isEmpty {
            message = "Quit Xcode first, or untick DerivedData and Device support."
            return
        }
        message = nil
        confirming = true
    }

    func deleteTicked() {
        guard confirming, !isDeleting else { return }
        confirming = false; isDeleting = true
        let targets = tickedItems
        Task {
            var freed: Int64 = 0, problems: [String] = []
            for (index, item) in targets.enumerated() {
                message = "Deleting \(index + 1) of \(targets.count): \(item.title)"
                do {
                    if item.category == .docker { try await CleanupDocker.clean() } else { try await rules.delete(item) }
                    freed += item.bytes ?? 0
                    items.removeAll { $0.id == item.id }
                } catch { problems.append(error.localizedDescription) }
            }
            isDeleting = false
            ticked = []
            refresh()
            message = problems.first.map { problems.count == 1 ? $0 : "\(problems.count) folders were not fully deleted. \($0)" }
            if freed > 0 { notice.show("Cleaned up", "Deleted", ToolFormat.bytes(freed)) }
        }
    }
}

// MARK: - View

struct CleanupView: View {
    @Bindable var model: CleanupModel
    let freeSpace: Int64
    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(ToolFormat.bytes(model.tickedBytes)).font(.system(size: 38, weight: .light, design: .rounded)).monospacedDigit().contentTransition(.numericText())
            Text("selected").foregroundStyle(.glassSecondary)
            Spacer()
            if model.isScanning { ProgressView().controlSize(.small); Text("Measuring…").font(.caption).foregroundStyle(.glassSecondary) }
            else { Text("\(ToolFormat.bytes(freeSpace)) free on this Mac").font(.caption).foregroundStyle(.glassSecondary) }
        }.frame(height: 46)
        ToolList(selected: model.selectedID, height: 366) { ForEach(model.rows) { row($0).id($0.id) } }
            .overlay { if model.rows.isEmpty { if model.isScanning { ProgressView() } else { Text("Nothing to clean up.").foregroundStyle(.glassSecondary) } } }
        Label("Never touched: Docker volumes, Xcode archives, simulators, and folders with files saved in git", systemImage: "lock.fill")
            .font(.caption).foregroundStyle(.glassSecondary).padding(.leading, 4)
        if model.confirming {
            ToolConfirm(title: "Delete \(ToolFormat.bytes(model.tickedBytes))?", detail: "\(model.ticked.count) \(model.ticked.count == 1 ? "item" : "items"), deleted straight away and not moved to the Trash.", action: "Delete",
                        cancel: { model.confirming = false }, confirm: model.deleteTicked)
        } else {
            HStack {
                if model.isDeleting { ProgressView().controlSize(.small) }
                if let message = model.message { Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2).help(message) }
                else { Text("Tab drives · ↑↓ select · Space tick · → contents · ⌘A all · ⌘⌫ delete").toolHints() }
                Spacer()
                Button("Clean up…") { model.review() }.buttonStyle(.glassProminent).tint(.teal).disabled(model.ticked.isEmpty || model.isScanning || model.isDeleting)
            }.frame(height: 58)
        }
    }
    @ViewBuilder private func row(_ row: CleanRow) -> some View {
        let selected = row.id == model.selectedID
        switch row {
        case .category(let category):
            let count = model.items(category).count
            HStack(spacing: 12) {
                checkbox(model.tick(category))
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title).font(.system(size: 13, weight: .semibold))
                    Text(category.cost).font(.caption).foregroundStyle(.glassSecondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if count > 1 {
                    Button { if model.expanded.contains(category) { model.expanded.remove(category) } else { model.expanded.insert(category) } } label: {
                        HStack(spacing: 4) { Text("\(count)"); Image(systemName: "chevron.right").rotationEffect(.degrees(model.expanded.contains(category) ? 90 : 0)) }.font(.caption).padding(6).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.glassSecondary).accessibilityLabel("Show \(count) items")
                }
                Text(ToolFormat.bytes(model.bytes(category))).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 80, alignment: .trailing)
            }
            .padding(.horizontal, 12).padding(.vertical, 9).toolRow(selected: selected)
            .onTapGesture { model.selectedID = row.id; model.toggle(row) }
        case .item(let item):
            HStack(spacing: 12) {
                checkbox(model.ticked.contains(item.id) ? .all : .none)
                Text(verbatim: item.title).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).help(item.path ?? item.title)
                Spacer(minLength: 8)
                Text(item.bytes.map(ToolFormat.bytes) ?? "…").font(.system(size: 12)).monospacedDigit().foregroundStyle(.glassSecondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6).toolRow(selected: selected, radius: 10).padding(.leading, 30)
            .onTapGesture { model.selectedID = row.id; model.toggle(row) }
        }
    }
    private func checkbox(_ tick: CleanTick) -> some View {
        Image(systemName: tick == .all ? "checkmark.square.fill" : tick == .some ? "minus.square.fill" : "square")
            .font(.system(size: 18)).foregroundStyle(tick == .none ? Color.glassSecondary : .teal)
            .accessibilityLabel(tick == .all ? "Ticked" : tick == .some ? "Partly ticked" : "Not ticked")
    }
}
