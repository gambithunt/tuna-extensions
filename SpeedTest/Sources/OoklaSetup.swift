import Foundation
import AppKit

enum OoklaVersionKind: Equatable { case official, deprecated, unknown }

enum OoklaSetupStatus: Equatable {
    case checking
    case ready(path: String)
    case needsTerms(path: String)
    case missing(hasBrew: Bool, conflict: Bool)
    case deprecatedOnly(path: String, hasBrew: Bool)
}

struct OoklaCandidate: Equatable {
    let path: String
    let isExecutable: Bool
    let versionOutput: String?
}

func classifyOoklaVersion(_ output: String) -> OoklaVersionKind {
    let firstLine = output.split(whereSeparator: \.isNewline).first.map(String.init) ?? output
    if firstLine.range(of: "Speedtest by Ookla", options: .caseInsensitive) != nil { return .official }
    if firstLine.range(of: "speedtest-cli", options: .caseInsensitive) != nil { return .deprecated }
    return .unknown
}

func resolveOoklaStatus(candidates: [OoklaCandidate], brewPresent: Bool, deprecatedSpeedtestCLI: Bool, termsAccepted: Bool = false) -> OoklaSetupStatus {
    for candidate in candidates where candidate.isExecutable {
        switch classifyOoklaVersion(candidate.versionOutput ?? "") {
        case .official: return termsAccepted ? .ready(path: candidate.path) : .needsTerms(path: candidate.path)
        case .deprecated: continue
        case .unknown: continue
        }
    }
    let deprecatedPath = candidates.first { $0.isExecutable && classifyOoklaVersion($0.versionOutput ?? "") == .deprecated }?.path
    if let deprecatedPath { return .deprecatedOnly(path: deprecatedPath, hasBrew: brewPresent) }
    return .missing(hasBrew: brewPresent, conflict: deprecatedSpeedtestCLI)
}

func ooklaInstallCommands(hasBrew: Bool, removeDeprecated: Bool) -> [String] {
    guard hasBrew else { return [] }
    var commands: [String] = []
    if removeDeprecated { commands.append("brew uninstall speedtest-cli --force") }
    commands += ["brew tap teamookla/speedtest", "brew update", "brew install speedtest --force"]
    return commands
}

func ooklaTerminalScript(commands: [String], runSpeedtest: Bool = true) -> String {
    var lines = ["#!/bin/bash", "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"", ""] + commands
    if !commands.isEmpty { lines += ["", "echo \"Installation finished. Run speedtest and review Ookla's terms when prompted.\""] }
    if runSpeedtest {
        lines += ["", "speedtest", "speedtest_status=$?", "if [[ $speedtest_status -ne 0 ]]; then echo \"speedtest exited with status $speedtest_status; review the output above.\"; fi"]
    }
    lines += ["", "echo \"You can close this window when finished.\"", "read -n 1 -s -r -p \"Press any key to close…\""]
    return lines.joined(separator: "\n") + "\n"
}

func openOoklaTerminal(commands: [String]) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpeedTest-\(UUID().uuidString)", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = commands.isEmpty ? "Review Ookla Terms.command" : "Install Ookla Speedtest.command"
        let script = directory.appendingPathComponent(name)
        try ooklaTerminalScript(commands: commands).write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    } catch { NSLog("Could not open Ookla setup terminal: %@", error.localizedDescription) }
}

func ooklaTermsAccepted(_ data: Data) -> Bool {
    guard let object = try? JSONSerialization.jsonObject(with: data),
          let root = object as? [String: Any],
          let settings = root["Settings"] as? [String: Any],
          let license = settings["LicenseAccepted"] as? String else { return false }
    return !license.isEmpty
}

func ooklaTermsAccepted(at url: URL, fileManager: FileManager = .default) -> Bool {
    guard let data = try? Data(contentsOf: url) else { return false }
    return ooklaTermsAccepted(data)
}

let ooklaDownloadURL = URL(string: "https://install.speedtest.net/app/cli/ookla-speedtest-1.3.0-macosx-universal.tgz")!
let ooklaInfoURL = URL(string: "https://www.speedtest.net/apps/cli")!
