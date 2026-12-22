import AppKit
import Darwin
import SwiftUI

// MARK: - Finding devices

struct ArpEntry: Equatable, Sendable { let ip: String, mac: String }
struct NetworkService: Hashable, Sendable { let ip: String, name: String, type: String, port: Int }

enum DeviceAction: String, Sendable {
    case open = "Open", ssh = "SSH", files = "Files", screen = "Screen", copy = "Copy IP"
    var symbol: String {
        switch self { case .open: "safari"; case .ssh: "terminal"; case .files: "folder"; case .screen: "display"; case .copy: "doc.on.doc" }
    }
}

struct NetworkDevice: Identifiable, Equatable, Sendable {
    let ip: String, mac: String
    var name: String, detail: String, symbol: String
    var actions: [DeviceAction]
    var webPort: Int? = nil
    var isNew = false
    var id: String { ip }

    /// Built from the numeric address only. Names come from other devices, so they never reach a URL.
    func url(_ action: DeviceAction) -> URL? {
        switch action {
        case .open: URL(string: webPort.map { $0 == 80 ? "http://\(ip)" : "http://\(ip):\($0)" } ?? "http://\(ip)")
        case .ssh: URL(string: "ssh://\(ip)")
        case .files: URL(string: "smb://\(ip)")
        case .screen: URL(string: "vnc://\(ip)")
        case .copy: nil
        }
    }
}

enum DevicesParser {
    static func arp(_ text: String) -> [ArpEntry] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ").map(String.init)
            guard let at = parts.firstIndex(of: "at"), at > 0, parts.count > at + 3, parts[at + 2] == "on", parts[at + 3].hasPrefix("en") else { return nil }
            let ip = parts[at - 1].trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            let bytes = parts[at + 1].split(separator: ":").compactMap { UInt8($0, radix: 16) }
            guard bytes.count == 6, bytes[0] & 1 == 0, isIPv4(ip), !ip.hasSuffix(".255"), let first = ip.split(separator: ".").first.flatMap({ Int($0) }), first < 224, seen.insert(ip).inserted else { return nil }
            return ArpEntry(ip: ip, mac: bytes.map { String(format: "%02x", $0) }.joined(separator: ":"))
        }
    }
    static func isIPv4(_ text: String) -> Bool { var address = in_addr(); return inet_pton(AF_INET, text, &address) == 1 }
    static func order(_ ip: String) -> UInt32 { var address = in_addr(); inet_pton(AF_INET, ip, &address); return UInt32(bigEndian: address.s_addr) }
    /// Phones and laptops use a made-up hardware address on Wi-Fi; a bit in the first byte marks it.
    static func isPrivateMAC(_ mac: String) -> Bool { UInt8(mac.prefix(2), radix: 16).map { $0 & 2 != 0 } ?? false }

    static func build(arp: [ArpEntry], services: Set<NetworkService>, names: [String: String], own: [String], gateway: String?, known: Set<String>?) -> [NetworkDevice] {
        var macs = Dictionary(arp.map { ($0.ip, $0.mac) }, uniquingKeysWith: { a, _ in a })
        for service in services where macs[service.ip] == nil && !own.contains(service.ip) { macs[service.ip] = "" }
        for ip in own { macs[ip] = macs[ip] ?? "" }
        if let gateway, isIPv4(gateway) { macs[gateway] = macs[gateway] ?? "" }
        return macs.map { ip, mac in
            let mine = services.filter { $0.ip == ip }.sorted { ($0.type, $0.name) < ($1.type, $1.name) }
            func has(_ types: String...) -> Bool { mine.contains { types.contains($0.type) } }
            let isOwn = own.contains(ip), isGateway = ip == gateway
            let preferred = ["_device-info._tcp.", "_airplay._tcp.", "_googlecast._tcp.", "_smb._tcp.", "_ipp._tcp.", "_printer._tcp.", "_ssh._tcp.", "_hap._tcp.", "_http._tcp."]
            let advertised = preferred.lazy.compactMap { type in mine.first { $0.type == type }?.name }.first ?? mine.first { $0.type != "_raop._tcp." && $0.type != "_companion-link._tcp." }?.name
            let hidden = mac.isEmpty ? false : isPrivateMAC(mac)
            let host = names[ip].map { $0.split(separator: ".").first.map(String.init) ?? $0 }
            let name = isOwn ? "This Mac" : isGateway ? "Router" : advertised ?? host ?? (hidden ? "Private device" : "Unknown device")
            var abilities: [String] = []
            if isGateway, let host { abilities.append(host) }
            if has("_ipp._tcp.", "_printer._tcp.") { abilities.append("Printer") }
            if has("_airplay._tcp.", "_raop._tcp.") { abilities.append("AirPlay") }
            if has("_googlecast._tcp.") { abilities.append("Google Cast") }
            if has("_hap._tcp.") { abilities.append("HomeKit") }
            if has("_smb._tcp.") { abilities.append("File sharing") }
            if has("_ssh._tcp.") { abilities.append("SSH") }
            if has("_rfb._tcp.") { abilities.append("Screen sharing") }
            let symbol = isOwn ? "laptopcomputer" : isGateway ? "wifi.router" : has("_ipp._tcp.", "_printer._tcp.") ? "printer" : has("_airplay._tcp.", "_raop._tcp.") ? "airplay.audio"
                : has("_googlecast._tcp.") ? "tv" : has("_hap._tcp.") ? "homekit" : has("_ssh._tcp.", "_smb._tcp.") ? "server.rack" : hidden ? "iphone" : "questionmark.circle"
            let web = mine.first { $0.type == "_http._tcp." }?.port
            var actions: [DeviceAction] = []
            if !isOwn {
                if isGateway || web != nil || has("_ipp._tcp.") { actions.append(.open) }
                if has("_ssh._tcp.") { actions.append(.ssh) }
                if has("_smb._tcp.") { actions.append(.files) }
                if has("_rfb._tcp.") { actions.append(.screen) }
            }
            actions.append(.copy)
            return NetworkDevice(ip: ip, mac: mac, name: name, detail: abilities.isEmpty ? (isOwn ? "You’re using it" : hidden ? "Hides its identity, often a phone or laptop" : "Doesn’t say what it is") : abilities.joined(separator: ", "),
                                 symbol: symbol, actions: actions, webPort: web, isNew: !mac.isEmpty && !isOwn && known.map { !$0.contains(mac) } ?? false)
        }.sorted { order($0.ip) < order($1.ip) }
    }
}

enum DevicesNetwork {
    static func interfaces() -> [(ip: String, mask: UInt32)] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: [(String, UInt32)] = []
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard String(cString: item.ifa_name).hasPrefix("en"), item.ifa_flags & UInt32(IFF_UP) != 0, let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), let mask = item.ifa_netmask else { continue }
            func value(_ pointer: UnsafeMutablePointer<sockaddr>) -> in_addr { pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr } }
            var ip = value(address), buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &ip, &buffer, socklen_t(buffer.count))
            let text = String(cString: buffer)
            if !text.hasPrefix("169.254.") { result.append((text, UInt32(bigEndian: value(mask).s_addr))) }
        }
        return result
    }

    /// Docker and virtual machines announce private addresses that aren't on the real network.
    static func isLocal(_ ip: String, to interfaces: [(ip: String, mask: UInt32)]) -> Bool {
        interfaces.contains { DevicesParser.order($0.ip) & $0.mask == DevicesParser.order(ip) & $0.mask }
    }

    static func sweepTargets(ip: String, mask: UInt32) -> [UInt32] {
        guard mask >= 0xFFFF_FF00, mask != .max else { return [] }
        let own = DevicesParser.order(ip), base = own & mask, last = base | ~mask
        guard last > base + 1 else { return [] }
        return ((base + 1)..<last).filter { $0 != own }
    }

    /// One tiny packet per address makes macOS look up who is there. Home-sized networks only.
    static func sweep() {
        let file = socket(AF_INET, SOCK_DGRAM, 0)
        guard file >= 0 else { return }
        defer { close(file) }
        _ = fcntl(file, F_SETFL, O_NONBLOCK)
        for target in Set(interfaces().flatMap { sweepTargets(ip: $0.ip, mask: $0.mask) }) {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(9).bigEndian; address.sin_addr.s_addr = target.bigEndian
            var byte: UInt8 = 0
            _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(file, &byte, 1, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            usleep(1500)
        }
    }

    static func reverseName(_ ip: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
                inet_pton(AF_INET, ip, &address.sin_addr)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD) } }
                continuation.resume(returning: result == 0 ? String(cString: host) : nil)
            }
        }
    }
}

/// Listens for devices announcing themselves over Bonjour.
@MainActor final class BonjourScanner: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    static let types = ["_ssh", "_smb", "_airplay", "_raop", "_http", "_ipp", "_printer", "_googlecast", "_hap", "_rfb", "_device-info", "_companion-link"].map { $0 + "._tcp." }
    private var browsers: [NetServiceBrowser] = [], services: [NetService] = []
    private(set) var found = Set<NetworkService>()
    var onChange: () -> Void = {}

    func start() {
        for type in Self.types {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }
    func stop() { browsers.forEach { $0.stop() }; services.forEach { $0.stop() }; browsers = []; services = [] }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 4)
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        for data in sender.addresses ?? [] {
            guard data.count >= MemoryLayout<sockaddr_in>.size else { continue }
            var address = sockaddr_in()
            withUnsafeMutableBytes(of: &address) { _ = data.copyBytes(to: $0) }
            guard address.sin_family == sa_family_t(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(buffer.count))
            let ip = String(cString: buffer)
            if !ip.hasPrefix("169.254."), !ip.hasPrefix("127.") { found.insert(NetworkService(ip: ip, name: sender.name, type: sender.type, port: sender.port)) }
        }
        onChange()
    }
}

// MARK: - Model

@MainActor @Observable final class DevicesModel {
    var devices: [NetworkDevice] = []
    var search = ""
    var selectedID: String?
    var actionIndex = 0
    var isScanning = false
    /// macOS returns an empty neighbour table to apps without Local Network access.
    var isRestricted = false
    let notice = ToolNotice()
    @ObservationIgnored var gateway: () -> String? = { nil }
    private var scan: Task<Void, Never>?
    private var bonjour: BonjourScanner?
    private static let knownKey = "delon.tools.devices.known"

    var filtered: [NetworkDevice] {
        search.isEmpty ? devices : devices.filter { "\($0.name) \($0.detail) \($0.ip) \($0.mac)".localizedCaseInsensitiveContains(search) }
    }
    var selected: NetworkDevice? { filtered.first { $0.id == selectedID } }

    func startIfNeeded() { if devices.isEmpty, !isScanning { refresh() } }
    func cancel() { scan?.cancel(); bonjour?.stop(); bonjour = nil; isScanning = false }

    func refresh() {
        cancel()
        isScanning = true
        let scanner = BonjourScanner()
        bonjour = scanner
        let stored = UserDefaults.standard.stringArray(forKey: Self.knownKey).map(Set.init)
        scan = Task { [weak self] in
            var entries: [ArpEntry] = [], names: [String: String] = [:]
            let interfaces = DevicesNetwork.interfaces(), own = interfaces.map(\.ip)
            @MainActor func publish() {
                guard let self, !Task.isCancelled else { return }
                devices = DevicesParser.build(arp: entries, services: scanner.found.filter { DevicesNetwork.isLocal($0.ip, to: interfaces) }, names: names, own: own, gateway: gateway(), known: stored)
                if selected == nil { selectedID = filtered.first?.id }
            }
            scanner.onChange = { publish() }
            scanner.start()
            entries = DevicesParser.arp(await ToolCommand.run("/usr/sbin/arp", ["-an"], timeout: 5).text)
            publish()
            await Task.detached { DevicesNetwork.sweep() }.value
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            entries = DevicesParser.arp(await ToolCommand.run("/usr/sbin/arp", ["-an"], timeout: 5).text)
            self?.isRestricted = entries.isEmpty && !interfaces.isEmpty
            publish()
            await withTaskGroup(of: (String, String?).self) { group in
                for ip in Set(entries.map(\.ip) + [self?.gateway()].compactMap { $0 }) { group.addTask { (ip, await DevicesNetwork.reverseName(ip)) } }
                for await (ip, name) in group { if let name { names[ip] = name; publish() } }
            }
            guard !Task.isCancelled, let self else { return }
            if entries.isEmpty { try? await Task.sleep(for: .seconds(2)) } else { UserDefaults.standard.set(Array((stored ?? []).union(entries.map(\.mac))).sorted(), forKey: Self.knownKey) }
            guard !Task.isCancelled else { return }
            scanner.stop()
            isScanning = false
        }
    }

    func handle(_ key: ToolKey, typing: Bool) -> Bool {
        switch key {
        case .up, .down:
            let list = filtered
            if let index = ToolSelection.step(list.firstIndex { $0.id == selectedID }, count: list.count, by: key == .up ? -1 : 1) { selectedID = list[index].id; actionIndex = 0 }
        case .left, .right:
            guard let selected, !typing || search.isEmpty else { return false }
            actionIndex = ToolSelection.step(min(actionIndex, selected.actions.count - 1), count: selected.actions.count, by: key == .left ? -1 : 1) ?? 0
        case .enter: if let selected { run(selected.actions[min(actionIndex, selected.actions.count - 1)], selected) }
        case .command("c"): if let selected { run(.copy, selected) }
        case .command("r"): refresh()
        case .escape where !search.isEmpty: search = ""
        default: return false
        }
        return true
    }

    func run(_ action: DeviceAction, _ device: NetworkDevice) {
        if action == .copy { notice.copy(device.ip, label: device.name) } else if let url = device.url(action) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - View

struct DevicesView: View {
    @Bindable var model: DevicesModel
    @FocusState private var searching: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.glassSecondary)
                TextField("Filter name or address", text: $model.search).textFieldStyle(.plain).focused($searching)
                if model.isScanning { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 12).frame(height: 38).background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            ScrollViewReader { proxy in
                ScrollView { LazyVStack(spacing: 6) { ForEach(model.filtered) { row($0).id($0.id) } }.padding(1) }
                    .onChange(of: model.selectedID) { _, id in if let id { proxy.scrollTo(id) } }
            }
            .overlay { if model.filtered.isEmpty { Text(model.isScanning ? "Looking for devices…" : "No devices found.").foregroundStyle(.glassSecondary) } }
            if model.isRestricted {
                HStack {
                    Label("macOS is hiding some devices. Allow Tuna under Local Network, then scan again.", systemImage: "lock.fill").font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("Open Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!) }.buttonStyle(.glass).controlSize(.small)
                }
            }
            Text("Tab connection · ↑↓ select · ←→ choose action · ↩ run · ⌘C copy IP · ⌘R scan").toolHints()
        }
        .onAppear { searching = true }
    }
    private func row(_ device: NetworkDevice) -> some View {
        let selected = device.id == model.selectedID
        return HStack(spacing: 12) {
            Image(systemName: device.symbol).font(.system(size: 17)).foregroundStyle(.teal).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: device.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if device.isNew { Text("New").font(.caption2.weight(.semibold)).foregroundStyle(.green) }
                }
                Text(verbatim: device.detail).font(.caption).foregroundStyle(.glassSecondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if selected {
                ForEach(Array(device.actions.enumerated()), id: \.element) { index, action in
                    Button { model.actionIndex = index; model.run(action, device) } label: { Label(action.rawValue, systemImage: action.symbol).labelStyle(.titleOnly) }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 24)
                        .background(index == min(model.actionIndex, device.actions.count - 1) ? Color.accentColor : Color.primary.opacity(0.1), in: Capsule())
                        .foregroundStyle(index == min(model.actionIndex, device.actions.count - 1) ? Color.white : .primary)
                }
            }
            Text(device.ip).font(.system(size: 12, design: .monospaced)).frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).toolRow(selected: selected)
        .onTapGesture { if model.selectedID != device.id { model.selectedID = device.id; model.actionIndex = 0 } }
    }
}
