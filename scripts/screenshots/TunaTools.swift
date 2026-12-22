import AppKit
import SwiftUI

// Every value here is invented. No tool scans the Mac or the network for these pictures.
@MainActor private func window<V: View>(_ view: V) -> NSWindow { ToolWindow(title: "sample", content: view, onKey: { _ in true }, onClose: {}).window }
private let gb: Int64 = 1_000_000_000

@MainActor private func ports() -> PortsModel {
    let now = Int(Date().timeIntervalSince1970), model = PortsModel()
    model.sockets = [(5173, "127.0.0.1", "node", 4210, 120), (8000, "*", "python3", 4188, 900), (3000, "*", "bun", 3977, 5400), (5432, "127.0.0.1", "postgres", 812, 90000), (6379, "127.0.0.1", "redis-server", 806, 90000)].map { port, address, name, pid, age in
        PortsSocket(id: "\(pid):\(address):\(port)", port: port, address: address, processName: name, pid: Int32(pid), uid: 501, executable: "/opt/homebrew/bin/\(name)", startTime: "\(now - age):0", parentPID: 1)
    }
    model.selected = model.sockets.first
    return model
}

@MainActor private func connection(_ tab: ConnectionTab) -> ConnectionModel {
    let model = ConnectionModel(), address = "192.168.1.20"
    model.tab = tab
    model.publicIP = "203.0.113.42"; model.gateway = "192.168.1.1"; model.routeInterface = "en0"
    model.interfaces = [ConnectionInterfaceInfo(name: "en0", addresses: [ConnectionAddress(address: address, interface: "en0", isIPv6: false)])]
    let details: [ConnectionCheck: String] = [.interface: "en0: \(address)", .publicIP: "203.0.113.42 · provider api.ipify.org", .route: "192.168.1.1 via en0", .dns: "example.com resolved using system DNS", .gateway: "2.1 ms · 0% loss", .internet: "8.4 ms · 0% loss"]
    for (check, detail) in details { model.checks[check] = ConnectionCheckResult(status: .success, detail: detail, timestamp: Date()) }
    model.selectedRow = 0
    func service(_ ip: String, _ name: String, _ type: String, _ port: Int) -> NetworkService { NetworkService(ip: ip, name: name, type: type, port: port) }
    model.devices.devices = DevicesParser.build(
        arp: [ArpEntry(ip: "192.168.1.1", mac: "00:00:5e:00:53:01"), ArpEntry(ip: "192.168.1.31", mac: "00:00:5e:00:53:31"), ArpEntry(ip: "192.168.1.40", mac: "00:00:5e:00:53:40"), ArpEntry(ip: "192.168.1.52", mac: "00:00:5e:00:53:52"), ArpEntry(ip: "192.168.1.77", mac: "02:00:5e:00:53:77")],
        services: [service("192.168.1.31", "Home Server", "_ssh._tcp.", 22), service("192.168.1.31", "Home Server", "_smb._tcp.", 445), service("192.168.1.31", "Home Server", "_http._tcp.", 8080), service("192.168.1.40", "Office Printer", "_ipp._tcp.", 631), service("192.168.1.52", "Living Room", "_airplay._tcp.", 7000)],
        names: [:], own: [address], gateway: "192.168.1.1", known: ["00:00:5e:00:53:01", "00:00:5e:00:53:31", "00:00:5e:00:53:52", "02:00:5e:00:53:77"])
    model.devices.selectedID = "192.168.1.31"
    return model
}

@MainActor private func hogs() -> HogsModel {
    let model = HogsModel()
    func group(_ name: String, _ path: String, _ memory: Double, _ cpu: Double, _ count: Int, locked: Bool = false) -> HogGroup {
        HogGroup(id: name, name: name, appPath: path, isProtected: locked, processes: (0..<count).map {
            HogProcess(pid: Int32(2000 + $0), uid: 501, cpu: cpu / Double(count), path: path + "/Contents/MacOS/" + name, memory: Int64(memory * 1_073_741_824) / Int64(count))
        })
    }
    model.groups = [group("Safari", "/Applications/Safari.app", 5.2, 18, 14), group("Xcode", "/Applications/Xcode.app", 4.1, 62, 6), group("Photos", "/System/Applications/Photos.app", 1.9, 4, 3), group("Music", "/System/Applications/Music.app", 0.8, 3, 2), group("Mail", "/System/Applications/Mail.app", 0.6, 1, 3), group("Finder", "/System/Library/CoreServices/Finder.app", 0.4, 1, 1, locked: true), group("Notes", "/System/Applications/Notes.app", 0.3, 0, 1)]
    model.system = HogsSystem(used: 17 * 1_073_741_824, total: 32 * 1_073_741_824, cpu: 0.24, pressure: "Normal")
    model.selectedID = "Safari"
    return model
}

@MainActor private func storage(_ tab: StorageTab) -> StorageModel {
    let cleanup = CleanupModel(notice: ToolNotice(), includeDocker: false)
    func item(_ category: CleanCategory, _ title: String, _ size: Double) -> CleanItem { CleanItem(id: category.rawValue + title, category: category, title: title, path: "/sample/" + title, bytes: Int64(size * Double(gb))) }
    cleanup.items = [item(.derivedData, "WeatherApp", 9.4), item(.derivedData, "Notes", 4.8), item(.nodeModules, "website", 1.9), item(.nodeModules, "dashboard", 1.2), item(.packageCaches, "npm", 3.1), item(.packageCaches, "Homebrew", 1.4), item(.swiftBuild, "command-line-tool", 0.9), item(.docker, "Unused images and build cache", 7.6)]
    cleanup.expanded = [.derivedData]
    cleanup.ticked = Set(cleanup.items(.derivedData).map(\.id) + cleanup.items(.packageCaches).map(\.id))
    cleanup.selectedID = cleanup.rows.first?.id
    let model = StorageModel(tab: tab, cleanup: cleanup)
    model.drives = [Drive(path: "/", name: "Macintosh HD", format: "APFS", total: 994 * gb, free: 312 * gb, isNetwork: false, isReadOnly: false), Drive(path: "/Volumes/Sample SSD", name: "Sample SSD", format: "APFS", total: 2000 * gb, free: 840 * gb, isNetwork: false, isReadOnly: false), Drive(path: "/Volumes/Archive", name: "Archive", format: "exFAT", total: 4000 * gb, free: 260 * gb, isNetwork: false, isReadOnly: false)]
    model.selectedID = "/Volumes/Sample SSD"
    model.speeds["/Volumes/Sample SSD"] = DriveSpeed(write: 912, read: 1004)
    return model
}

@main struct Screenshots {
    @MainActor static func main() {
        Capture.run {
            await Capture.shoot(window(PortsView(model: ports())), "ports")
            await Capture.shoot(window(ConnectionView(model: connection(.connection))), "connection")
            await Capture.shoot(window(ConnectionView(model: connection(.devices))), "lan")
            await Capture.shoot(window(HogsView(model: hogs())), "hogs")
            await Capture.shoot(window(StorageView(model: storage(.drives))), "storage")
            await Capture.shoot(window(StorageView(model: storage(.cleanup))), "cleanup")
        }
    }
}
