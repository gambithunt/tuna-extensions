import Foundation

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

        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        fixture.arguments = ["-m", "http.server", "38765", "--bind", "127.0.0.1"]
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
            discovered = sockets?.first(where: { $0.pid == fixture.processIdentifier && $0.port == 38765 })
            if discovered != nil { break }
        }
        guard let target = discovered else { fail("FAIL: controlled HTTP fixture was not discovered") }
        check(target.pid == fixture.processIdentifier, "discovery identifies exact fixture PID")
        check(target.endpoint == "http://127.0.0.1:38765", "fixture endpoint")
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
