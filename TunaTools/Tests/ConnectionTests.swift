import Foundation

@main
struct ConnectionTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        print("PASS: \(message)")
    }

    @MainActor static func main() async {
        check(ConnectionDiagnostics.isIPAddress("192.0.2.10"), "IPv4 validation")
        check(ConnectionDiagnostics.isIPAddress("2001:db8::1"), "IPv6 validation")
        check(!ConnectionDiagnostics.isIPAddress("example.com"), "hostname rejected as IP")

        let route = ConnectionDiagnostics.parseRoute("   gateway: 192.0.2.1\n   interface: en0\n")
        check(route.gateway == "192.0.2.1" && route.interface == "en0", "route parser")
        let ping = ConnectionDiagnostics.parsePing("3 packets transmitted, 2 packets received, 33.3% packet loss\nround-trip min/avg/max/stddev = 1.0/4.25/8.0/2.0 ms")
        check(ping.sent == 3 && ping.received == 2 && ping.averageMS == 4.25, "ping parser and average")
        check(ConnectionDiagnostics.parseDNS(";; ->>HEADER<<- opcode: QUERY, status: NOERROR\n;; ANSWER SECTION:\nexample.com. 60 IN A 192.0.2.1"), "DNS success parser")
        check(!ConnectionDiagnostics.parseDNS(";; ->>HEADER<<- opcode: QUERY, status: NOERROR\n;; ANSWER: 0"), "DNS no-answer parser")
        check(!ConnectionDiagnostics.parseDNS(";; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN\n;; ANSWER SECTION:"), "DNS NXDOMAIN parser")
        check(!ConnectionDiagnostics.parseDNS(";; connection timed out; no servers could be reached"), "DNS failure parser")

        let timeout = ConnectionDiagnostics.run("/bin/sleep", ["2"], timeout: 0.1)
        check(timeout.timedOut, "bounded process timeout")

        let model = ConnectionModel()
        model.start()
        model.cancel()
        try? await Task.sleep(for: .milliseconds(150))
        check(model.checks.values.allSatisfy { $0.status != .success && $0.status != .failure }, "cancelled generation does not publish stale results")

        model.publicIPProvider = { "198.51.100.7" }
        model.start()
        try? await Task.sleep(for: .milliseconds(100))
        check(model.publicIP == "198.51.100.7" && model.checks[.publicIP]?.status == .success, "injected public IP success")
        model.publicIPProvider = { throw URLError(.timedOut) }
        model.start()
        check(model.publicIP == nil && model.gateway == nil && model.routeInterface == nil && model.interfaces.isEmpty, "refresh clears stale summary")
        try? await Task.sleep(for: .milliseconds(100))
        check(model.publicIP == nil && model.checks[.publicIP]?.status == .failure, "injected public IP failure does not retain stale IP")
        model.cancel()
        // Reset the injection point so the real diagnostic below exercises the HTTPS
        // provider (api.ipify.org) rather than the throwing stub set above.
        model.publicIPProvider = nil

        if ProcessInfo.processInfo.environment["CONNECTION_REAL"] == "1" {
            print("REAL DIAGNOSTIC (bounded; offline is an outcome):")
            model.start()
            try? await Task.sleep(for: .seconds(7))
            for check in ConnectionCheck.allCases { print("\(check.rawValue): \(model.checks[check]?.detail ?? "no result")") }
            model.cancel()
        } else {
            print("SKIP: real diagnostic (set CONNECTION_REAL=1 to opt in)")
        }
        print("All connection tests passed")
    }
}
