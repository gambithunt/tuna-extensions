import AppKit
import Foundation

// Uses throwaway fixtures only: no real project, drive, app or Docker data is changed.

private func check(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    if !condition() { fputs("FAILED line \(line): \(message)\n", stderr); exit(1) }
}
private let files = FileManager.default
private func folder(_ path: String) { try! files.createDirectory(atPath: path, withIntermediateDirectories: true) }
private func write(_ path: String, _ text: String = "x") { folder((path as NSString).deletingLastPathComponent); try! text.write(toFile: path, atomically: true, encoding: .utf8) }
private func git(_ path: String, _ arguments: String...) async {
    let result = await ToolCommand.run("/usr/bin/git", ["-C", path, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments)
    check(result.ok, "git \(arguments): \(result.errorText)")
}

@main struct ToolsTests {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--sleep") { sleep(60); return }
        let root = String(cString: realpath(NSTemporaryDirectory(), nil)!) + "/tunatools-tests-" + UUID().uuidString
        folder(root)
        defer { try? files.removeItem(atPath: root) }
        await runner()
        try await hogs()
        await cleanupRules(root + "/rules")
        await cleanupModel(root + "/model")
        try await drives(root + "/drive")
        devices()
        try await media(root + "/media")
        print("Passed hogs, cleanup, drives, devices and media checks.")
    }

    @MainActor static func runner() async {
        let slow = await ToolCommand.run("/bin/sleep", ["20"], timeout: 0.3)
        check(slow.timedOut && !slow.ok, "a slow tool must time out")
        let big = await ToolCommand.run("/usr/bin/seq", ["1", "200000"])
        check(big.ok && big.text.hasSuffix("200000\n"), "large output must arrive complete")
        let missing = await ToolCommand.run("/no/such/tool", [])
        check(!missing.ok, "a missing tool must fail")
    }

    @MainActor static func hogs() async throws {
        let text = """
          10     0   1.5   1000 /System/Library/CoreServices/WindowServer
          20   501  12.0 200000 /Applications/Web Thing.app/Contents/MacOS/Web Thing
          21   501   3.0 100000 /Applications/Web Thing.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper
          22   501   9.0 900000 /System/Library/Frameworks/V.framework/VM.xpc/Contents/MacOS/VM
          30   501   0.5   5000 /opt/homebrew/bin/node
          31   501   0.5   5000 /opt/homebrew/bin/node
          40   501   0.1   9000 /System/Applications/Music.app/Contents/MacOS/Music
          50   501   0.1   9000 /Applications/Tuna.app/Contents/MacOS/Tuna
        """
        var list = HogsParser.parse(text)
        check(list.count == 8, "every row must parse")
        list[3].responsiblePath = "/Applications/Web Thing.app/Contents/MacOS/Web Thing"
        let groups = Dictionary(uniqueKeysWithValues: HogsParser.group(list, user: 501, launcherPath: "/Applications/Tuna.app").map { ($0.name, $0) })
        check(groups["Web Thing"]?.processes.count == 3, "helpers and system services must join their app")
        check(groups["Web Thing"]?.memory == 1_200_000 * 1024, "group memory must add up")
        check(groups["node"]?.processes.count == 2 && groups["node"]?.isProtected == false, "tools group by path")
        check(groups["WindowServer"]?.isProtected == true && groups["Tuna"]?.isProtected == true, "macOS and Tuna are protected")
        check(groups["Music"]?.isProtected == false, "Apple’s own apps can be quit")
        check(HogsParser.group(list, user: 777, launcherPath: "").allSatisfy(\.isProtected), "other users’ processes are protected")

        let child = Process()
        child.executableURL = URL(fileURLWithPath: HogsIdentity.path(getpid())!); child.arguments = ["--sleep"]
        try child.run()
        try await Task.sleep(for: .milliseconds(300))
        let live = await HogsSampler.processes() ?? []
        guard let sample = live.first(where: { $0.pid == child.processIdentifier }) else { check(false, "child must be listed"); return }
        check(sample.memory > 0 && !sample.startTime.isEmpty, "child must have details")
        var stale = sample; stale.startTime = "1:1"
        func wrap(_ process: HogProcess) -> HogGroup { HogGroup(id: process.path, name: "child", appPath: nil, isProtected: false, processes: [process]) }
        check(!HogsSafety.quit(wrap(stale)) && child.isRunning, "a reused process number must never be stopped")
        check(!HogsSafety.quit(HogGroup(id: "x", name: "x", appPath: nil, isProtected: true, processes: [sample])) && child.isRunning, "protected groups must never be stopped")
        check(HogsSafety.quit(wrap(sample)), "a verified process can be stopped")
        child.waitUntilExit()
        check(HogsSampler.memoryUsed() > 0 && HogsSampler.ticks() != nil, "system totals must be readable")
    }

    @MainActor static func cleanupRules(_ home: String) async {
        let code = home + "/Documents/code", rules = CleanupRules(home: home, codeRoot: code)
        write(code + "/web/package.json"); write(code + "/web/node_modules/a/index.js")
        write(code + "/web/node_modules/a/node_modules/b/index.js")
        write(code + "/nopackage/node_modules/a.js")
        write(code + "/linked/package.json"); write(home + "/elsewhere/keep.txt")
        try! files.createSymbolicLink(atPath: code + "/linked/node_modules", withDestinationPath: home + "/elsewhere")
        write(code + "/tracked/package.json"); write(code + "/tracked/node_modules/mine.js")
        await git(code + "/tracked", "init", "-q"); await git(code + "/tracked", "add", "-f", "."); await git(code + "/tracked", "commit", "-qm", "t")
        write(code + "/swift/Package.swift"); write(code + "/swift/.build/debug/x.o")
        write(code + "/ignored/.gitignore", ".build/\n"); write(code + "/ignored/.build/x.o"); await git(code + "/ignored", "init", "-q")
        write(code + "/unignored/.build/notes.txt"); await git(code + "/unignored", "init", "-q")
        write(code + "/plain/.build/notes.txt")
        let derived = home + "/Library/Developer/Xcode/DerivedData"
        write(derived + "/App-abcdefghijklmnopqrstuvwxyzab/x"); write(home + "/Library/Developer/Xcode/Archives/keep/x")
        write(home + "/Library/Developer/Xcode/iOS DeviceSupport/Phone 1/x"); write(home + "/.npm/_cacache/x")

        func found(_ category: CleanCategory) async -> Set<String> { Set(await rules.candidates(category).compactMap(\.path)) }
        let modules = await found(.nodeModules), builds = await found(.swiftBuild)
        check(modules == [code + "/web/node_modules"], "only real, untracked, top-level node_modules: \(modules)")
        check(builds == [code + "/swift/.build", code + "/ignored/.build"], "only package or git-ignored build folders: \(builds)")
        let data = await rules.candidates(.derivedData)
        check(data.map(\.title) == ["App"], "Xcode’s hash must be hidden")
        let support = await found(.deviceSupport), caches = await found(.packageCaches)
        check(support.count == 1 && caches == [home + "/.npm/_cacache"], "device support and caches")

        for path in [home, "/", derived, code, code + "/web", home + "/Library/Developer/Xcode/Archives/keep", code + "/web/../web/node_modules", code + "/linked/node_modules", code + "/tracked/node_modules"] {
            for category in CleanCategory.allCases {
                let allowed = await rules.allows(path, category)
                check(!allowed, "\(path) must never be allowed as \(category)")
            }
        }
        do { try await rules.delete(CleanItem(id: "x", category: .nodeModules, title: "x", path: code + "/linked/node_modules")); check(false, "a link must be refused") } catch {}
        try! files.createSymbolicLink(atPath: code + "/web/node_modules/outside", withDestinationPath: home + "/elsewhere")
        do { try await rules.delete(CleanItem(id: "x", category: .nodeModules, title: "x", path: code + "/web/node_modules")) } catch { check(false, "\(error)") }
        check(!files.fileExists(atPath: code + "/web/node_modules") && files.fileExists(atPath: code + "/web/package.json"), "only the chosen folder goes")
        check(files.fileExists(atPath: home + "/elsewhere/keep.txt"), "links inside must not be followed")

        let docker = """
        {"Reclaimable":"15.58GB (43%)","Type":"Images"}
        {"Reclaimable":"1.102MB (4%)","Type":"Containers"}
        {"Reclaimable":"1.59GB (45%)","Type":"Local Volumes"}
        {"Reclaimable":"1.45GB","Type":"Build Cache"}
        """
        check(CleanupDocker.reclaimable(docker) == 17_030_000_000, "Docker volumes must not be counted")
        check(CleanupDocker.reclaimable("") == nil, "no Docker, no row")
    }

    @MainActor static func cleanupModel(_ home: String) async {
        let code = home + "/Documents/code"
        for name in ["one", "two", "three"] { write(code + "/\(name)/package.json"); write(code + "/\(name)/node_modules/x.js", String(repeating: name, count: 9000)) }
        let model = CleanupModel(notice: ToolNotice(), rules: CleanupRules(home: home, codeRoot: code), includeDocker: false)
        func settle() async { for _ in 0..<200 { try? await Task.sleep(for: .milliseconds(50)); if !model.isScanning && !model.isDeleting { return } }; check(false, "cleanup must settle") }
        model.refresh(); await settle()
        check(model.items.count == 3 && model.ticked.isEmpty, "nothing may be ticked to begin with")
        _ = model.handle(.commandDelete); check(!model.confirming, "nothing ticked, nothing to confirm")
        _ = model.handle(.space); check(model.tick(.nodeModules) == .all, "space ticks")
        _ = model.handle(.space); check(model.tick(.nodeModules) == .none, "space again unticks")
        _ = model.handle(.command("a")); check(model.ticked.count == 3, "⌘A ticks all")
        _ = model.handle(.command("a")); check(model.ticked.isEmpty, "⌘A again unticks all")
        _ = model.handle(.right); _ = model.handle(.down); _ = model.handle(.space)
        check(model.ticked.count == 1 && model.tick(.nodeModules) == .some, "single folders can be ticked")
        _ = model.handle(.commandDelete); check(model.confirming, "⌘⌫ asks first")
        _ = model.handle(.escape); check(!model.confirming && model.items.count == 3, "Escape cancels")
        let gone = model.tickedItems[0].path!
        _ = model.handle(.commandDelete); _ = model.handle(.enter); await settle()
        check(!files.fileExists(atPath: gone) && model.items.count == 2 && model.message == nil, "only the ticked folder is deleted: \(model.message ?? "")")
    }

    @MainActor static func drives(_ path: String) async throws {
        let list = DriveList.read()
        check(list.first?.path == "/" && list[0].total > 0 && list[0].free > 0, "the startup drive comes first")
        folder(path)
        let speed = try await DriveSpeedTest.run(in: path, free: 100_000_000_000, seconds: 1, limit: 200_000_000) { _ in }
        check(speed.write > 0 && speed.read > 0, "speeds must be measured")
        do { _ = try await DriveSpeedTest.run(in: path, free: 1000) { _ in }; check(false, "a full drive must be refused") } catch {}
        let job = Task { try await DriveSpeedTest.run(in: path, free: 100_000_000_000) { _ in } }
        try await Task.sleep(for: .milliseconds(100)); job.cancel(); _ = try? await job.value
        check(try! files.contentsOfDirectory(atPath: path).isEmpty, "the test file must always be removed")
        let blockers = DriveBlockers.parse("p1\ncResolve\nf1\nn/Volumes/A/x\nf2\nn/Volumes/A/y\np2\ncFinder\nf3\nn/Volumes/A\n")
        check(blockers == [DriveBlocker(name: "Resolve", files: 2), DriveBlocker(name: "Finder", files: 1)], "open files must be counted per app")
    }

    @MainActor static func devices() {
        let arp = DevicesParser.arp("""
        ? (192.168.1.1) at 9e:5:d6:1:2:3 on en7 ifscope [ethernet]
        ? (192.168.1.1) at 9e:5:d6:1:2:3 on en0 ifscope [ethernet]
        ? (192.168.1.9) at (incomplete) on en0 ifscope [ethernet]
        ? (192.168.1.31) at a4:ce:da:1:2:3 on en0 ifscope [ethernet]
        ? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]
        ? (224.0.0.251) at 1:0:5e:0:0:fb on en0 ifscope permanent [ethernet]
        ? (172.17.0.2) at 2:42:ac:11:0:2 on bridge100 ifscope [bridge]
        """)
        check(arp == [ArpEntry(ip: "192.168.1.1", mac: "9e:05:d6:01:02:03"), ArpEntry(ip: "192.168.1.31", mac: "a4:ce:da:01:02:03")], "only real neighbours: \(arp)")
        let services: Set = [NetworkService(ip: "192.168.1.31", name: "pi; rm -rf", type: "_ssh._tcp.", port: 22), NetworkService(ip: "192.168.1.31", name: "pi", type: "_smb._tcp.", port: 445)]
        let built = DevicesParser.build(arp: arp, services: services, names: [:], own: ["192.168.1.24"], gateway: "192.168.1.1", known: ["9e:05:d6:01:02:03"])
        check(built.map(\.name) == ["Router", "This Mac", "pi"], "names: \(built.map(\.name))")
        check(built[2].actions == [.ssh, .files, .copy] && built[2].isNew && !built[0].isNew, "actions follow what a device offers")
        check(built[2].url(.ssh)?.absoluteString == "ssh://192.168.1.31", "links use the address, never the advertised name")
        check(DevicesParser.build(arp: [], services: [], names: [:], own: ["192.168.1.24"], gateway: "192.168.1.1", known: nil).map(\.name) == ["Router", "This Mac"], "the router shows even when macOS hides the rest")
        let home = [(ip: "192.168.1.24", mask: UInt32(0xFFFF_FF00))]
        check(DevicesNetwork.isLocal("192.168.1.31", to: home) && !DevicesNetwork.isLocal("172.17.0.1", to: home), "Docker addresses are left out")
        check(DevicesNetwork.sweepTargets(ip: "192.168.1.24", mask: 0xFFFF_FF00).count == 253, "home networks are scanned")
        check(DevicesNetwork.sweepTargets(ip: "10.0.0.5", mask: 0xFFFF_0000).isEmpty, "large networks are not")
    }

    @MainActor static func media(_ path: String) async throws {
        guard let ffmpeg = ToolCommand.find("ffmpeg") else { print("Skipped media: ffmpeg is not installed."); return }
        folder(path)
        let clip = path + "/A 'clip'.mov"
        let made = await ToolCommand.run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "testsrc2=s=2560x1440:r=25:d=2", "-f", "lavfi", "-i", "sine=r=48000:d=2", "-c:v", "prores_videotoolbox", "-profile:v", "hq", "-c:a", "pcm_s24le", "-timecode", "14:22:08:11", clip], timeout: 60)
        check(made.ok, made.errorText)
        let original = try Data(contentsOf: URL(fileURLWithPath: clip))
        let info = try await MediaEngine.inspect(clip)
        check(info.videoCodec == "ProRes 422 HQ" && info.width == 2560 && info.fps == 25 && info.timecode == "14:22:08:11" && info.audioBits == 24 && info.chroma == "4:2:2" && info.depth == "10-bit", "specs: \(info)")
        let picture = await MediaEngine.thumbnail(info)
        check(picture.flatMap(NSImage.init(data:)) != nil, "a thumbnail must load")
        for output in MediaOutput.allCases {
            let result = try await MediaEngine.inspect(try await MediaEngine.make(output, from: info) { _ in })
            check(abs(result.duration - 2) < 0.2, "\(output) must keep its length")
            switch output {
            case .proxy: check(result.videoCodec == "ProRes 422 Proxy" && result.width == 1920 && result.height == 1080 && result.timecode == "14:22:08:11", "proxy: \(result)")
            case .preview: check(result.videoCodec == "H.264" && result.height == 1080 && result.audioCodec == "AAC", "preview: \(result)")
            case .hevc: check(result.videoCodec == "HEVC" && result.width == 2560 && result.depth == "10-bit", "hevc: \(result)")
            case .audio: check(!result.hasVideo && result.audioBits == 24, "audio: \(result)")
            }
        }
        let second = try await MediaEngine.make(.audio, from: info) { _ in }
        check(second.hasSuffix("_audio-2.wav"), "nothing may be overwritten")
        let before = try files.contentsOfDirectory(atPath: path).sorted()
        let job = Task { try await MediaEngine.make(.hevc, from: info) { _ in } }
        try await Task.sleep(for: .milliseconds(60)); job.cancel()
        do { _ = try await job.value; check(false, "a stopped job must not finish") } catch {}
        check(try! files.contentsOfDirectory(atPath: path).sorted() == before, "a stopped job must leave nothing behind")
        check(try! Data(contentsOf: URL(fileURLWithPath: clip)) == original, "the original must be untouched")
        write(path + "/not.mov", "hello")
        do { _ = try await MediaEngine.inspect(path + "/not.mov"); check(false, "junk must be refused") } catch {}
    }
}
