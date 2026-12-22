import Foundation

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [VideoPromptProgress] = []

    func append(_ value: VideoPromptProgress) {
        lock.lock()
        events.append(value)
        lock.unlock()
    }

    func snapshot() -> [VideoPromptProgress] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

@main struct VideoPromptTests {
    static func main() async throws {
        let args = CommandLine.arguments
        precondition(args.count == 4, "usage: video-prompt-tests BUNDLED_TOOLS VIDEO OUTPUT")
        let files = FileManager.default
        let tools = VideoPromptToolchain(folder: URL(fileURLWithPath: args[1]))
        let video = URL(fileURLWithPath: args[2])
        let output = URL(fileURLWithPath: args[3])
        let info = try await VideoPromptEngine.inspect(video, using: tools)
        let log = ProgressLog()
        let report = try await VideoPromptEngine.generate(video: video, info: info, destination: output, using: tools) { log.append($0) }
        let events = log.snapshot()
        precondition(events.first?.fraction == 0 && events.last?.fraction == 1 && report.frameCount > 0)
        precondition(events.contains { $0.stage == "Analyzing frames…" && $0.fraction > (info.hasAudio ? 0.72 : 0) })
        let transcript = try String(contentsOf: report.folder.appendingPathComponent("transcript.txt"), encoding: .utf8)
        if info.hasAudio {
            precondition(events.contains { $0.stage.hasPrefix("Transcribing") && $0.fraction > 0.1 })
            precondition(!transcript.isEmpty && !transcript.contains("(no narration audio detected)"))
        } else {
            precondition(transcript == "(no narration audio detected)\n")
        }
        let markdown = try String(contentsOf: report.prompt, encoding: .utf8)
        precondition(markdown.contains("Selected screenshots: \(report.frameCount)"))
        let frames = try files.contentsOfDirectory(at: report.folder.appendingPathComponent("frames"), includingPropertiesForKeys: [.fileSizeKey])
        precondition(frames.count == report.frameCount)
        for frame in frames {
            let bytes = try frame.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            precondition(bytes > 0 && markdown.contains("frames/\(frame.lastPathComponent)"))
        }

        let abort = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let cancelled = Task {
            try await VideoPromptEngine.generate(video: video, info: info, destination: abort, using: tools) { _ in }
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled generation produced a report")
        } catch is CancellationError {
            precondition(!files.fileExists(atPath: abort.path))
            let left = try files.contentsOfDirectory(atPath: output.deletingLastPathComponent().path)
            precondition(!left.contains { $0.hasPrefix(".video-prompt-") })
        }
        let markers = VideoPromptEngine.parseSRT("1\n00:00:01,050 --> 00:00:02,000\nWatch this.\n\n2\n00:00:03,000 --> 00:00:04,000\nIt moved.")
        precondition(markers.count == 2 && markers[0].start == 1.05 && markers[0].marker && !markers[1].marker)
        print("Generated \(report.frameCount) screenshots. Progress, report contents, and cancellation verified.")
        print(report.prompt.path)
    }
}
