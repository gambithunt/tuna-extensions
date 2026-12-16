import Foundation
import TunaKit

@main struct ExtensionLoadTests {
    @MainActor static func main() async throws {
        let bundle = Bundle(path: CommandLine.arguments[1])!
        try bundle.loadAndReturnError()
        guard let entry = bundle.principalClass as? Extension.Type else { fatalError("Missing extension entry point") }
        let ext = try entry.init(bundle: bundle)
        precondition(ext.metadata.displayName == "speedtest")
        let registration = ext.registeredCatalogs.first!
        let catalog = registration.catalogType.init(definition: registration.definition)
        precondition(catalog.objects.first?.id == "speed-test", "Command must resolve before any scheduled scan")
        precondition((catalog as? StartupScanningCatalog)?.scansOnStartup == false)
        let command = catalog.objects.first
        await catalog.scan()
        precondition(catalog.objects.first === command, "Rescanning must preserve the live command instance")
        precondition(catalog.objects.count == 1)
        precondition(catalog.objects.first?.title == "speedtest")
        precondition(catalog.objects.first is CommandItem)
        print("Passed extension bundle loading, declaration and searchable command checks using Tuna's installed framework.")
    }
}
