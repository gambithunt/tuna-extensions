import Foundation
import TunaKit

@objc(SpeedTestExtension)
public final class SpeedTestExtension: Extension {
    public override var declaration: ExtensionDeclaration? {
        ExtensionDeclaration(
            metadata: ExtensionMetadata(displayName: "speedtest", author: "Delon",
                description: "Measure your connection in a native Liquid Glass window.", iconName: "speedometer"),
            compatibility: ExtensionDeclarationCompatibility(minTuna: "0.118", minTunaKit: "1.25.0"),
            catalogs: [CatalogDeclaration(id: "delon.speedtest.commands", type: SpeedTestCatalog.self,
                name: "speedtest", presentation: .source, enabledByDefault: true, initialGlobalScope: .all)]
        )
    }
}

public final class SpeedTestCatalog: Catalog, StartupScanningCatalog {
    public let identifier: String
    public let name: String
    public let scansOnStartup = false
    public let objects: [CatalogItem]
    public required init(definition: CatalogDefinition) {
        identifier = definition.identifier
        name = definition.name
        // This is a static command. It must resolve as soon as the catalog is
        // registered, even while Tuna's other sources are still scanning.
        objects = [CommandItem(id: "speed-test", title: "speedtest", symbol: "speedometer",
            detail: "Test download, upload and latency in a Liquid Glass window", tintColor: .systemTeal,
            headlessEligibility: .requiresInterface, executionPolicy: .dismiss) {
                SpeedTestWindow.showFromLauncher()
                return .success
            }]
    }
    public func scan() async {
        reportScanFinished()
    }
}
