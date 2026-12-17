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

        // Keyboard row selection moves without wrapping and starts at either end.
        check(ConnectionSelection.next(nil, count: 6, down: true) == 0, "first Down selects first row")
        check(ConnectionSelection.next(nil, count: 6, down: false) == 5, "first Up selects last row")
        check(ConnectionSelection.next(0, count: 6, down: true) == 1, "Down advances one row")
        check(ConnectionSelection.next(5, count: 6, down: true) == 5, "Down clamps at last row")
        check(ConnectionSelection.next(5, count: 6, down: false) == 4, "Up moves back one row")
        check(ConnectionSelection.next(0, count: 6, down: false) == 0, "Up clamps at first row")
        check(ConnectionSelection.next(nil, count: 0, down: true) == nil, "no rows means no selection on Down")
        check(ConnectionSelection.next(nil, count: 0, down: false) == nil, "no rows means no selection on Up")
        check(ConnectionSelection.next(0, count: 0, down: true) == nil, "no rows clears stale selection")

        // Copy shortcuts operate on plain snapshots.
        let v6 = ConnectionAddress(address: "2001:db8::10", interface: "en0", isIPv6: true)
        let v4 = ConnectionAddress(address: "192.0.2.10", interface: "en0", isIPv6: false)
        let snapshot = ConnectionSnapshot(
            publicIP: "203.0.113.5",
            interfaces: [ConnectionInterfaceInfo(name: "en0", addresses: [v6, v4])],
            gateway: "192.0.2.1",
            routeInterface: "en0")
        check(ConnectionCopy.value(for: "1", snapshot: snapshot)?.label == "Public IP"
              && ConnectionCopy.value(for: "1", snapshot: snapshot)?.value == "203.0.113.5", "shortcut 1 copies public IP")
        check(ConnectionCopy.value(for: "2", snapshot: snapshot)?.label == "Local IP"
              && ConnectionCopy.value(for: "2", snapshot: snapshot)?.value == "192.0.2.10", "shortcut 2 copies route interface IPv4")
        check(ConnectionCopy.value(for: "3", snapshot: snapshot)?.label == "Gateway"
              && ConnectionCopy.value(for: "3", snapshot: snapshot)?.value == "192.0.2.1", "shortcut 3 copies gateway")
        check(ConnectionCopy.value(for: "4", snapshot: snapshot)?.label == "Interface"
              && ConnectionCopy.value(for: "4", snapshot: snapshot)?.value == "en0", "shortcut 4 copies interface name")
        check(ConnectionCopy.value(for: "5", snapshot: snapshot) == nil, "unknown shortcut has no value")

        let interfaceFallback = ConnectionSnapshot(interfaces: [
            ConnectionInterfaceInfo(name: "en0", addresses: [v6, v4]),
            ConnectionInterfaceInfo(name: "utun0", addresses: [ConnectionAddress(address: "10.0.0.2", interface: "utun0", isIPv6: false)])
        ])
        check(ConnectionCopy.value(for: "4", snapshot: interfaceFallback)?.value == "en0", "interface falls back to first interface when route interface is nil")
        check(ConnectionCopy.value(for: "2", snapshot: interfaceFallback)?.value == "192.0.2.10", "local IP falls back to first interface IPv4")
        let ipv6Only = ConnectionSnapshot(interfaces: [ConnectionInterfaceInfo(name: "en0", addresses: [v6])])
        check(ConnectionCopy.value(for: "2", snapshot: ipv6Only)?.value == "2001:db8::10", "local IP falls back to first address when interface has no IPv4")

        let empty = ConnectionSnapshot()
        check((1...4).allSatisfy { ConnectionCopy.value(for: Character("\($0)"), snapshot: empty) == nil }, "missing values are unavailable")
        check(ConnectionCopy.unavailableToast(for: "1") == "Public IP not available yet", "unavailable toast names public IP")
        let dashed = ConnectionSnapshot(publicIP: "—", interfaces: [], gateway: "  ", routeInterface: "—")
        check(ConnectionCopy.value(for: "1", snapshot: dashed) == nil
              && ConnectionCopy.value(for: "3", snapshot: dashed) == nil
              && ConnectionCopy.value(for: "4", snapshot: dashed) == nil, "dash and blank values are unavailable")
        check(ConnectionCopy.copiedToast(for: ("Public IP", "203.0.113.5")) == "Copied public IP · 203.0.113.5", "public IP copy toast")
        check(ConnectionCopy.copiedToast(for: ("Local IP", "192.0.2.10")) == "Copied local IP · 192.0.2.10", "local IP copy toast")
        let row = ConnectionCheckResult(status: .success, detail: "4.2 ms · 3/3 received (0% loss)")
        check(ConnectionCopy.rowValue(for: .gateway, result: row) == "Gateway ping: 4.2 ms · 3/3 received (0% loss)", "row copy value")
        check(ConnectionCopy.rowValue(for: .gateway, result: ConnectionCheckResult(status: .running, detail: "Checking…")) == nil, "running row is unavailable")
        check(ConnectionCopy.rowValue(for: .gateway, result: ConnectionCheckResult(status: .success, detail: "—")) == nil, "dash row is unavailable")

        let connectedPath = PathSignature(status: .satisfied, interfaceTypes: ["wifi"], interfaceNames: ["en0"])
        check(!shouldRefresh(old: nil, new: connectedPath), "initial path callback is ignored")
        check(!shouldRefresh(old: connectedPath, new: connectedPath), "unchanged path does not refresh")
        check(shouldRefresh(old: connectedPath, new: PathSignature(status: .unsatisfied, interfaceTypes: ["wifi"], interfaceNames: ["en0"])), "status change refreshes")
        check(shouldRefresh(old: connectedPath, new: PathSignature(status: .satisfied, interfaceTypes: ["wifi"], interfaceNames: ["en1"])), "interface name change refreshes")
        check(shouldRefresh(old: connectedPath, new: PathSignature(status: .satisfied, interfaceTypes: ["wiredEthernet"], interfaceNames: ["en0"])), "interface type change refreshes")
        check(shouldRefresh(old: connectedPath, new: PathSignature(status: .satisfied, interfaceTypes: ["wifi"], interfaceNames: ["en0"], isExpensive: true)), "expensive path change refreshes")
        check(shouldRefresh(old: connectedPath, new: PathSignature(status: .satisfied, interfaceTypes: ["wifi"], interfaceNames: ["en0"], isConstrained: true)), "constrained path change refreshes")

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
