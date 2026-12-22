import Foundation

/// Asks macOS for an unused port, so a server left running elsewhere can't fail the test.
private func freePort() -> Int {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    precondition(descriptor >= 0)
    defer { close(descriptor) }
    var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0 }
    }
    precondition(bound)
    return Int(UInt16(bigEndian: address.sin_port))
}

@main
struct PortsTests {
    static func main() async {
        var checks = 0
        var cleanup: (() -> Void)?
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            guard condition() else { cleanup?(); fatalError("FAIL: \(name)") }
            checks += 1
        }
        func fail(_ message: String) -> Never {
            cleanup?()
            fatalError(message)
        }

        let sample = "p1234\ncdevserver\nu501\nn127.0.0.1:8080\nfIPv4\nn[::1]:8080\nfIPv6\nn*:443\n"
        let parsed = PortsParser.parseLsof(sample)
        check(parsed.count == 3, "one PID can yield several socket records")
        check(parsed.contains { $0.pid == 1234 && $0.port == 8080 && $0.address == "127.0.0.1" }, "IPv4 address and port parse")
        check(parsed.contains { $0.port == 8080 && $0.address == "[::1]" }, "IPv6 record parse")
        check(parsed.first(where: { $0.port == 443 })?.endpoint == "http://localhost:443", "wildcard endpoint")
        check(PortsParser.parseLsof("not lsof output").isEmpty, "malformed output is ignored")

        func socket(port: Int, address: String = "127.0.0.1", startTime: String) -> PortsSocket {
            PortsSocket(id: "\(port):\(address):\(startTime)", port: port, address: address, processName: "proc",
                        pid: Int32(port), uid: 0, executable: "", startTime: startTime, parentPID: 0)
        }
        let ordered = PortsOrdering.newestFirst([
            socket(port: 8080, startTime: "100:0"),
            socket(port: 9090, startTime: "200:500"),
            socket(port: 3000, startTime: "200:1000"),
        ])
        check(ordered.map(\.startTime) == ["200:1000", "200:500", "100:0"], "newest start time sorts first")
        let tied = PortsOrdering.newestFirst([
            socket(port: 9000, address: "127.0.0.1", startTime: "300:0"),
            socket(port: 300, address: "127.0.0.1", startTime: "300:0"),
            socket(port: 300, address: "0.0.0.0", startTime: "300:0"),
            socket(port: 300, address: "[::1]", startTime: "300:0"),
        ])
        check(tied.map { "\($0.port):\($0.address)" } == ["300:0.0.0.0", "300:127.0.0.1", "300:[::1]", "9000:127.0.0.1"],
              "equal start times tie-break by port then address")
        let unparseable = PortsOrdering.newestFirst([
            socket(port: 500, startTime: ""),
            socket(port: 600, startTime: "garbage"),
            socket(port: 700, startTime: "5"),
            socket(port: 800, startTime: "5:nope"),
            socket(port: 900, startTime: "1:2:3"),
            socket(port: 400, startTime: "250:0"),
            socket(port: 100, startTime: "50:0"),
        ])
        check(unparseable.map(\.port) == [400, 100, 500, 600, 700, 800, 900],
              "unparseable start times sort last and tie-break by port")
        check(PortsOrdering.startDate("1700000000:500000") == Date(timeIntervalSince1970: 1700000000.5), "start time parses to date")
        check(PortsOrdering.relativeAge(startTime: "") == nil && PortsOrdering.relativeAge(startTime: "bad") == nil, "unparseable start time has no relative age")
        let now = Date(timeIntervalSince1970: 1700000300.5)
        let age = PortsOrdering.relativeAge(startTime: "1700000000:500000", now: now)
        check(age != nil && !(age ?? "").isEmpty, "relative age formats for valid start time")
        let newerAge = PortsOrdering.relativeAge(startTime: "1700000299:500000", now: now)
        check(newerAge != nil && newerAge != age, "different start times yield different relative ages")
        check(PortsSelection.next(nil, count: 3, down: true) == 0 && PortsSelection.next(0, count: 3, down: true) == 1 && PortsSelection.next(2, count: 3, down: true) == 2, "selection clamps and starts at first row")
        check(PortsWeb.isLikelyWeb(port: 3000, processName: "node"), "common web port is openable")
        check(PortsWeb.isLikelyWeb(port: 5173, processName: "vite"), "known dev server is openable")
        check(!PortsWeb.isLikelyWeb(port: 5432, processName: "postgres"), "postgres is not openable")
        check(!PortsWeb.isLikelyWeb(port: 5000, processName: "ControlCenter"), "ControlCenter AirPlay port is not openable")
        let oldSocket = socket(port: 3000, startTime: "1:0")
        let newSocket = socket(port: 4000, startTime: "2:0")
        check(newIDs(previous: [oldSocket], current: [oldSocket, newSocket]) == [newSocket.id], "new socket diff identifies only additions")
        check(newIDs(previous: [], current: [newSocket]) == [newSocket.id], "empty previous snapshot identifies current sockets")

        let port = freePort()
        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        fixture.arguments = ["-m", "http.server", String(port), "--bind", "127.0.0.1"]
        fixture.standardOutput = Pipe(); fixture.standardError = Pipe()
        do { try fixture.run() } catch { fatalError("Cannot launch fixture: \(error)") }
        func terminateFixture() {
            let pid = fixture.processIdentifier
            guard pid > 0 else { return }
            if fixture.isRunning { kill(pid, SIGTERM) }
            let deadline = Date().addingTimeInterval(1.5)
            while fixture.isRunning && Date() < deadline { usleep(10_000) }
            if fixture.isRunning { kill(pid, SIGKILL) }
            fixture.waitUntilExit()
        }
        cleanup = { terminateFixture() }
        defer { cleanup?() }

        var discovered: PortsSocket?
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(100))
            let sockets = try? await PortsDiscovery.sockets()
            discovered = sockets?.first(where: { $0.pid == fixture.processIdentifier && $0.port == port })
            if discovered != nil { break }
        }
        guard let target = discovered else { fail("FAIL: controlled HTTP fixture was not discovered") }
        check(target.pid == fixture.processIdentifier, "discovery identifies exact fixture PID")
        check(target.endpoint == "http://127.0.0.1:\(port)", "fixture endpoint")
        let wrongIdentity = PortsSocket(id: target.id, port: target.port, address: target.address, processName: target.processName, pid: target.pid, uid: target.uid, executable: target.executable, startTime: "0:0", parentPID: target.parentPID)
        do { try await PortsSafety.stop(wrongIdentity); fail("FAIL: wrong identity was accepted") } catch { checks += 1 }
        let gone = PortsSocket(id: target.id, port: 1, address: target.address, processName: target.processName, pid: target.pid, uid: target.uid, executable: target.executable, startTime: target.startTime, parentPID: target.parentPID)
        do { try await PortsSafety.stop(gone); fail("FAIL: changed socket was accepted") } catch { checks += 1 }
        let selfTarget = PortsSocket(id: "self", port: 1, address: "127.0.0.1", processName: "self", pid: getpid(), uid: getuid(), executable: target.executable, startTime: target.startTime, parentPID: getppid())
        do { try await PortsSafety.stop(selfTarget); fail("FAIL: self-stop was accepted") } catch { checks += 1 }
        let protected = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "system", executable: "/System/Library/CoreServices/system", startTime: "1:1")
        check(!PortsSafety.isDevelopmentProcess(protected), "OS binary is protected")
        let xcodePython = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "Python", executable: "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python", startTime: "1:1")
        check(PortsSafety.isDevelopmentProcess(xcodePython), "Xcode framework Python is allowed")
        let pythonOrg = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "Python", executable: "/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python", startTime: "1:1")
        check(PortsSafety.isDevelopmentProcess(pythonOrg), "python.org framework Python is allowed")
        let homebrewPython = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "Python", executable: "/opt/homebrew/Cellar/python@3.13/3.13.1/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python", startTime: "1:1")
        check(PortsSafety.isDevelopmentProcess(homebrewPython), "Homebrew framework Python is allowed")
        let safari = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "Safari", executable: "/Applications/Safari.app/Contents/MacOS/Safari", startTime: "1:1")
        check(!PortsSafety.isDevelopmentProcess(safari), "GUI app is protected")
        let systemPython = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "Python", executable: "/System/Library/Frameworks/Python.framework/Versions/X/Resources/Python.app/Contents/MacOS/Python", startTime: "1:1")
        check(!PortsSafety.isDevelopmentProcess(systemPython), "system framework Python is protected")
        do { try await PortsSafety.stop(target) } catch { fail("FAIL: stopping fixture failed: \(error)") }
        for _ in 0..<20 where fixture.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
        check(!fixture.isRunning, "only exact fixture receives SIGTERM")
        print("Passed \(checks) parser and controlled-process checks.")
    }
}
