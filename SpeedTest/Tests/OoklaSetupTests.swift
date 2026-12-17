import Foundation

@main struct OoklaSetupTests {
    static func main() {
        func check(_ value: Bool, _ name: String) { guard value else { fatalError("FAIL: \(name)") } }
        let official = "Speedtest by Ookla 1.3.0.102 (bcc05cbb15) Darwin 27.3.0 arm64"
        let deprecated = "speedtest-cli 2.1.3"
        check(classifyOoklaVersion(official) == .official, "official version")
        check(classifyOoklaVersion(deprecated) == .deprecated, "deprecated version")
        check(classifyOoklaVersion("unknown") == .unknown, "unknown version")
        check(resolveOoklaStatus(candidates: [OoklaCandidate(path: "/custom/speedtest", isExecutable: true, versionOutput: official)], brewPresent: true, deprecatedSpeedtestCLI: false, termsAccepted: true) == .ready(path: "/custom/speedtest"), "ready")
        check(resolveOoklaStatus(candidates: [OoklaCandidate(path: "/custom/speedtest", isExecutable: true, versionOutput: official)], brewPresent: true, deprecatedSpeedtestCLI: false) == .needsTerms(path: "/custom/speedtest"), "needs terms")
        check(resolveOoklaStatus(candidates: [], brewPresent: false, deprecatedSpeedtestCLI: true) == .missing(hasBrew: false, conflict: true), "missing conflict")
        check(resolveOoklaStatus(candidates: [OoklaCandidate(path: "/usr/local/bin/speedtest", isExecutable: true, versionOutput: deprecated)], brewPresent: true, deprecatedSpeedtestCLI: true) == .deprecatedOnly(path: "/usr/local/bin/speedtest", hasBrew: true), "deprecated only")
        let install = ooklaInstallCommands(hasBrew: true, removeDeprecated: true)
        check(install == ["brew uninstall speedtest-cli --force", "brew tap teamookla/speedtest", "brew update", "brew install speedtest --force"], "exact install commands")
        check(ooklaInstallCommands(hasBrew: true, removeDeprecated: false) == ["brew tap teamookla/speedtest", "brew update", "brew install speedtest --force"], "exact commands without uninstall")
        check(!ooklaTerminalScript(commands: install).contains("accept"), "never auto accept terms")
        check(ooklaTerminalScript(commands: []).contains("export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\""), "terminal path")
        check(ooklaTerminalScript(commands: []).contains("speedtest_status=$?"), "terminal keeps prompt after failure")
        check(ooklaTermsAccepted(Data(#"{"Settings":{"LicenseAccepted":"hash"}}"#.utf8)), "accepted terms")
        check(!ooklaTermsAccepted(Data(#"{"Settings":{}}"#.utf8)), "missing license key")
        check(!ooklaTermsAccepted(Data(#"{"Settings":{"LicenseAccepted":""}}"#.utf8)), "empty license key")
        check(!ooklaTermsAccepted(Data("not json".utf8)), "invalid terms JSON")
        check(!ooklaTermsAccepted(at: URL(fileURLWithPath: "/tmp/no-such-speedtest-cli.json")), "missing terms file")
        print("Passed Ookla setup checks.")
    }
}
