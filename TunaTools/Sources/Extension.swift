import AppKit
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
                description: "Native tools for ports, network, storage, running apps and media files.",
                iconName: "wrench.and.screwdriver"),
            compatibility: ExtensionDeclarationCompatibility(minTuna: "0.118", minTunaKit: "1.25"),
            catalogs: [CatalogDeclaration(
                id: "delon.tools.commands",
                type: TunaToolsCatalog.self,
                name: "tools",
                presentation: .source,
                enabledByDefault: true,
                initialGlobalScope: .all)],
            actionCatalogs: [ActionCatalogDeclaration(id: "delon.tools.actions", type: TunaToolsActions.self, name: "tools")]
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
                },
            Self.window("lan", "wifi.router", "Find devices on this network", .systemTeal) { ConnectionWindow.showFromLauncher(tab: .devices) },
            Self.window("hogs", "gauge.with.dots.needle.67percent", "See which apps use the most memory and CPU", .systemOrange) { HogsWindow.showFromLauncher() },
            Self.window("storage", "externaldrive", "Drive space, speed test and eject", .systemIndigo) { StorageWindow.showFromLauncher() },
            Self.window("cleanup", "bubbles.and.sparkles.fill", "Clear developer files that can be rebuilt", .systemPurple) { StorageWindow.showFromLauncher(.cleanup) },
            Self.window("media", "film", "Inspect a clip, or make a proxy from it", .systemPink) { MediaWindow.showFromLauncher() }
        ]
    }

    private static func window(_ id: String, _ symbol: String, _ detail: String, _ tint: NSColor, show: @escaping @MainActor @Sendable () -> Void) -> CommandItem {
        CommandItem(id: id, title: id, symbol: symbol, detail: detail, tintColor: tint, headlessEligibility: .requiresInterface, executionPolicy: .dismiss) {
            commandLog.notice("Resolved \(id, privacy: .public) command")
            show()
            return .success
        }
    }

    public func scan() async {
        reportScanFinished()
    }
}

/// Adds "Inspect Media" to video and audio files selected in Tuna.
@MainActor public final class TunaToolsActions: ActionCatalog {
    public let identifier: String
    public let name: String
    public let actions: [CatalogAction]

    public required init(definition: ActionCatalogDefinition) {
        identifier = definition.identifier
        name = definition.name
        let inspect = PredicateAwareAction(id: "delon.tools.inspect-media", title: "Inspect Media") { subject, _ in
            guard let file = subject as? FileSystemEntity else { return .failure("Select a video or audio file first.") }
            MediaWindow.showFromLauncher(path: file.url.path)
            return .success
        }
        inspect.systemSymbolName = "film"
        inspect.symbolTintColor = .systemPink
        inspect.supportedSubjectTypes = [.file]
        inspect.subjectPredicate = { ($0 as? FileSystemEntity).map { MediaFiles.accepts($0.url) } ?? false }
        let videoPrompt = PredicateAwareAction(id: "delon.tools.video-prompt", title: VideoPromptWindow.title) { subject, _ in
            guard let file = subject as? FileSystemEntity, MediaFiles.acceptsVideo(file.url) else {
                return .failure("Select a video file first.")
            }
            VideoPromptWindow.showFromLauncher(video: file.url, bundle: Bundle(for: TunaToolsExtension.self))
            return .success
        }
        videoPrompt.systemSymbolName = "film"
        videoPrompt.symbolTintColor = .systemTeal
        videoPrompt.supportedSubjectTypes = [.file]
        videoPrompt.subjectPredicate = { ($0 as? FileSystemEntity).map { MediaFiles.acceptsVideo($0.url) } ?? false }
        videoPrompt.batchCallback = { subjects, _ in
            guard subjects.count == 1, let file = subjects.first as? FileSystemEntity, MediaFiles.acceptsVideo(file.url) else {
                return .failure("Select one video file.")
            }
            VideoPromptWindow.showFromLauncher(video: file.url, bundle: Bundle(for: TunaToolsExtension.self))
            return .success
        }
        actions = [inspect, videoPrompt]
    }
}

enum MediaFiles {
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "mxf", "mkv", "avi", "webm", "mts", "m2ts", "mpg", "mpeg"]
    static let extensions = videoExtensions.union(["wav", "aif", "aiff", "mp3", "m4a", "flac", "aac"])
    static func accepts(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
    static func acceptsVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }
}
