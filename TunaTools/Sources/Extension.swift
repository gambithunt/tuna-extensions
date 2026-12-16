import Foundation
import OSLog
import TunaKit

private let commandLog = Logger(subsystem: "com.delon.tuna.tools", category: "command")

@objc(TunaToolsExtension)
public final class TunaToolsExtension: Extension {
    public override var declaration: ExtensionDeclaration? {
        ExtensionDeclaration(
            metadata: ExtensionMetadata(
                displayName: "TunaTools",
                author: "Delon",
                description: "Native tools for inspecting ports and testing connections.",
                iconName: "wrench.and.screwdriver"),
            compatibility: ExtensionDeclarationCompatibility(minTuna: "0.118", minTunaKit: "1.25"),
            catalogs: [CatalogDeclaration(
                id: "delon.tools.commands",
                type: TunaToolsCatalog.self,
                name: "tools",
                presentation: .source,
                enabledByDefault: true,
                initialGlobalScope: .all)]
        )
    }
}

public final class TunaToolsCatalog: Catalog, StartupScanningCatalog {
    public let identifier: String
    public let name: String
    public let scansOnStartup = false
    public let objects: [CatalogItem]

    public required init(definition: CatalogDefinition) {
        identifier = definition.identifier
        name = definition.name
        objects = [
            CommandItem(
                id: "ports", title: "ports", symbol: "network",
                detail: "Inspect listening network ports",
                tintColor: .systemBlue, headlessEligibility: .requiresInterface,
                executionPolicy: .dismiss) {
                    commandLog.notice("Resolved ports command")
                    PortsWindow.showFromLauncher()
                    return .success
                },
            CommandItem(
                id: "connection", title: "connection", symbol: "network.badge.shield.half.filled",
                detail: "Inspect the current network connection",
                tintColor: .systemGreen, headlessEligibility: .requiresInterface,
                executionPolicy: .dismiss) {
                    commandLog.notice("Resolved connection command")
                    ConnectionWindow.showFromLauncher()
                    return .success
                }
        ]
    }

    public func scan() async {
        reportScanFinished()
    }
}
