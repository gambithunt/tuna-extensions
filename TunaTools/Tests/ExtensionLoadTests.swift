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
        precondition(catalog.objects.map(\.id) == ["ports", "connection", "lan", "hogs", "storage", "cleanup", "media"],
                     "Commands must resolve before any scheduled scan")
        precondition(catalog.objects.map(\.title) == ["ports", "connection", "lan", "hogs", "storage", "cleanup", "media"])
        let objects = catalog.objects
        precondition(objects.allSatisfy { $0 is CommandItem })
        await catalog.scan()
        precondition(catalog.objects.count == 7)
        precondition(catalog.objects[0] === objects[0] && catalog.objects[1] === objects[1],
                     "Rescanning must preserve live command instances")
        precondition(ext.registeredActionCatalogs.count == 1)
        let actions = ext.registeredActionCatalogs[0]
        let registeredActions = actions.catalogType.init(definition: actions.definition).actions
        let inspect = registeredActions.first as? PredicateAwareAction
        func file(_ path: String) -> FileSystemEntity { FileSystemEntity(displayName: path, url: URL(fileURLWithPath: path), kind: .file) }
        precondition(inspect?.subjectPredicate?(file("/tmp/a.MOV")) == true && inspect?.subjectPredicate?(file("/tmp/a.txt")) == false,
                     "Inspect Media must appear for clips only")
        let videoPrompt = registeredActions.first { $0.id == "delon.tools.video-prompt" } as? PredicateAwareAction
        precondition(videoPrompt?.title == "video to prompt")
        precondition(videoPrompt?.subjectPredicate?(file("/tmp/screen recording.MOV")) == true)
        precondition(videoPrompt?.subjectPredicate?(file("/tmp/audio.wav")) == false)
        precondition(videoPrompt?.subjectPredicate?(file("/tmp/file.txt")) == false)
        let resources = bundle.resourceURL!.appendingPathComponent("VideoPrompt")
        for executable in ["ffmpeg", "ffprobe", "whisper-cli"] {
            precondition(FileManager.default.isExecutableFile(atPath: resources.appendingPathComponent(executable).path))
        }
        precondition(FileManager.default.isReadableFile(atPath: resources.appendingPathComponent("ggml-base.en.bin").path))
        print("Passed TunaTools bundle loading, cold catalog resolution, and static scan checks.")
    }
}
