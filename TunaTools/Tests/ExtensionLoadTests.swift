import Foundation
import TunaKit

@main struct ExtensionLoadTests {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 2,
              let bundle = Bundle(path: CommandLine.arguments[1]) else {
            fatalError("usage: extension-load-tests FRAMEWORK")
        }
        try bundle.loadAndReturnError()
        guard let entry = bundle.principalClass as? Extension.Type else {
            fatalError("Missing TunaTools extension entry point")
        }
        let ext = try entry.init(bundle: bundle)
        precondition(ext.metadata.displayName == "TunaTools")
        precondition(ext.registeredCatalogs.count == 1)
        let registration = ext.registeredCatalogs[0]
        precondition(registration.definition.identifier == "delon.tools.commands")
        let catalog = registration.catalogType.init(definition: registration.definition)
        precondition((catalog as? StartupScanningCatalog)?.scansOnStartup == false,
                     "The static catalog must not be scanned at startup")
        precondition(catalog.objects.map(\.id) == ["ports", "connection"],
                     "Commands must resolve before any scheduled scan")
        precondition(catalog.objects.map(\.title) == ["ports", "connection"])
        let objects = catalog.objects
        precondition(objects.allSatisfy { $0 is CommandItem })
        await catalog.scan()
        precondition(catalog.objects.count == 2)
        precondition(catalog.objects[0] === objects[0] && catalog.objects[1] === objects[1],
                     "Rescanning must preserve live command instances")
        print("Passed TunaTools bundle loading, cold catalog resolution, and static scan checks.")
    }
}
