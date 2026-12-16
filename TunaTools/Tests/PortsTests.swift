import Foundation

@main
struct PortsTests {
    static func main() async {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            guard condition() else { fatalError("FAIL: \(name)") }
            checks += 1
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
        defer { if fixture.isRunning { kill(fixture.processIdentifier, SIGTERM) } }

        var discovered: PortsSocket?
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(100))
            let sockets = try? await PortsDiscovery.sockets()
            discovered = sockets?.first(where: { $0.pid == fixture.processIdentifier && $0.port == 38765 })
            if discovered != nil { break }
        }
        guard let target = discovered else { fatalError("FAIL: controlled HTTP fixture was not discovered") }
        check(target.pid == fixture.processIdentifier, "discovery identifies exact fixture PID")
        check(target.endpoint == "http://127.0.0.1:38765", "fixture endpoint")
        let wrongIdentity = PortsSocket(id: target.id, port: target.port, address: target.address, processName: target.processName, pid: target.pid, uid: target.uid, executable: target.executable, startTime: "0:0", parentPID: target.parentPID)
        do { try await PortsSafety.stop(wrongIdentity); fatalError("FAIL: wrong identity was accepted") } catch { checks += 1 }
        let gone = PortsSocket(id: target.id, port: 1, address: target.address, processName: target.processName, pid: target.pid, uid: target.uid, executable: target.executable, startTime: target.startTime, parentPID: target.parentPID)
        do { try await PortsSafety.stop(gone); fatalError("FAIL: changed socket was accepted") } catch { checks += 1 }
        let selfTarget = PortsSocket(id: "self", port: 1, address: "127.0.0.1", processName: "self", pid: getpid(), uid: getuid(), executable: target.executable, startTime: target.startTime, parentPID: getppid())
        do { try await PortsSafety.stop(selfTarget); fatalError("FAIL: self-stop was accepted") } catch { checks += 1 }
        let protected = PortsProcessIdentity(pid: 1, parentPID: 0, uid: getuid(), command: "system", executable: "/System/Library/CoreServices/system", startTime: "1:1")
        check(!PortsSafety.isDevelopmentProcess(protected), "OS binary is protected")
        try! await PortsSafety.stop(target)
        for _ in 0..<20 where fixture.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
        check(!fixture.isRunning, "only exact fixture receives SIGTERM")
        print("Passed \(checks) parser and controlled-process checks.")
    }
}
