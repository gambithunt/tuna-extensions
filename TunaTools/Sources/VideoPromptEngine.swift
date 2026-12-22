import Foundation

struct VideoPromptToolchain: Sendable {
    let folder: URL

    init(folder: URL) { self.folder = folder }

    init(bundle: Bundle) {
        folder = (bundle.resourceURL ?? bundle.bundleURL).appendingPathComponent("VideoPrompt")
    }

    func executable(_ name: String) throws -> String {
        let path = folder.appendingPathComponent(name).path
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw MediaError.failed("The TunaTools bundle is missing \(name). Reinstall the extension.")
        }
        return path
    }

    func model() throws -> URL {
        let url = folder.appendingPathComponent("ggml-base.en.bin")
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw MediaError.failed("The TunaTools bundle is missing its Whisper model. Reinstall the extension.")
        }
        return url
    }
}

struct VideoPromptProgress: Sendable {
    let stage: String
    let fraction: Double
}

enum VideoPromptEngine {
    struct Segment: Sendable {
        let start: Double
        let text: String

        var marker: Bool {
            text.range(of: #"\b(mark|this is the bug|here'?s the problem|this is wrong|expected|this should|watch this)\b"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    struct Frame: Sendable {
        let time: Double
        let score: Double
        var marker = false
    }

    struct Sample {
        let time: Double
        let signature: [Double]
    }

    struct Report: Sendable {
        let folder: URL
        let frameCount: Int

        var prompt: URL { folder.appendingPathComponent("prompt.md") }
    }

    static func destination(for video: URL) -> URL {
        let stem = video.deletingPathExtension().lastPathComponent + "-report"
        let folder = video.deletingLastPathComponent()
        var destination = folder.appendingPathComponent(stem, isDirectory: true)
        var number = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(stem)-\(number)", isDirectory: true)
            number += 1
        }
        return destination
    }

    static func inspect(_ video: URL, using tools: VideoPromptToolchain) async throws -> MediaInfo {
        let probe = try tools.executable("ffprobe")
        let result = await ToolProcess().run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", video.path], timeout: 20)
        try Task.checkCancellation()
        guard result.ok, let info = MediaInfo.parse(result.data, path: video.path), info.hasVideo,
              info.width > 0, info.height > 0, info.duration.isFinite, info.duration > 0 else {
            throw MediaError.failed("The selected file is not a readable video.")
        }
        return info
    }

    static func generate(video: URL, info: MediaInfo, destination: URL, using tools: VideoPromptToolchain,
                         progress: @escaping @Sendable (VideoPromptProgress) -> Void) async throws -> Report {
        let ffmpeg = try tools.executable("ffmpeg")
        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let partial = parent.appendingPathComponent(".video-prompt-\(UUID().uuidString)", isDirectory: true)
        let work = files.temporaryDirectory.appendingPathComponent("video-prompt-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? files.removeItem(at: partial)
            try? files.removeItem(at: work)
        }
        try files.createDirectory(at: partial, withIntermediateDirectories: false)
        try files.createDirectory(at: work, withIntermediateDirectories: false)

        var segments: [Segment] = []
        if info.hasAudio {
            let whisper = try tools.executable("whisper-cli")
            let model = try tools.model()
            let audio = work.appendingPathComponent("audio.wav")
            progress(.init(stage: "Extracting audio…", fraction: 0))
            try await runFFmpeg(ffmpeg, ["-i", video.path, "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", audio.path],
                                duration: info.duration, range: 0...0.1, stage: "Extracting audio…", progress: progress)
            segments = try await transcribe(audio, whisper: whisper, model: model, in: work, progress: progress)
        }

        let frameStart = info.hasAudio ? 0.72 : 0
        let raw = work.appendingPathComponent("signatures.gray")
        let width = 128
        let height = max(2, Int((Double(info.height) * Double(width) / Double(info.width) / 2).rounded(.toNearestOrEven)) * 2)
        progress(.init(stage: "Analyzing frames…", fraction: frameStart))
        try await runFFmpeg(ffmpeg, ["-i", video.path, "-vf", "fps=2,scale=\(width):\(height),format=gray",
                                    "-f", "rawvideo", "-pix_fmt", "gray", raw.path],
                            duration: info.duration, range: frameStart...0.88, stage: "Analyzing frames…", progress: progress)
        let frames = selectFrames(try readSamples(raw, width: width, height: height), duration: info.duration, segments: segments)
        let frameFolder = partial.appendingPathComponent("frames", isDirectory: true)
        try files.createDirectory(at: frameFolder, withIntermediateDirectories: false)
        for (index, frame) in frames.enumerated() {
            let stage = "Saving screenshot \(index + 1) of \(frames.count)…"
            progress(.init(stage: stage, fraction: 0.88 + 0.1 * Double(index) / Double(frames.count)))
            let name = frameName(index)
            let time = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), frame.time)
            let result = await ToolProcess().run(ffmpeg, ["-nostdin", "-v", "error", "-ss", time, "-i", video.path,
                "-frames:v", "1", "-vf", "scale='min(1280,iw)':-2", "-q:v", "4", frameFolder.appendingPathComponent(name).path], timeout: nil)
            try checked(result, stage: "Could not save \(name)")
            guard files.fileExists(atPath: frameFolder.appendingPathComponent(name).path) else {
                throw MediaError.failed("Could not save \(name). FFmpeg returned no frame.")
            }
        }

        progress(.init(stage: "Writing report…", fraction: 0.98))
        try writeReport(to: partial, video: video, duration: info.duration, segments: segments, frames: frames)
        try Task.checkCancellation()
        try files.moveItem(at: partial, to: destination)
        progress(.init(stage: "Report ready", fraction: 1))
        return Report(folder: destination, frameCount: frames.count)
    }

    private static func runFFmpeg(_ executable: String, _ arguments: [String], duration: Double, range: ClosedRange<Double>,
                                  stage: String, progress: @escaping @Sendable (VideoPromptProgress) -> Void) async throws {
        let result = await ToolProcess().run(executable, ["-nostdin", "-v", "error", "-progress", "pipe:1", "-nostats"] + arguments,
                                             timeout: nil, onLine: { line in
            guard line.hasPrefix("out_time_us="), let time = Double(line.dropFirst(12)) else { return }
            let fraction = min(1, max(0, time / 1_000_000 / duration))
            progress(.init(stage: stage, fraction: range.lowerBound + (range.upperBound - range.lowerBound) * fraction))
        })
        try checked(result, stage: stage)
    }

    private static func transcribe(_ audio: URL, whisper: String, model: URL, in folder: URL,
                                   progress: @escaping @Sendable (VideoPromptProgress) -> Void) async throws -> [Segment] {
        let base = folder.appendingPathComponent("transcript")
        let srt = base.appendingPathExtension("srt")
        let args = ["-m", model.path, "-f", audio.path, "-osrt", "-of", base.path, "--print-progress"]
        let percent: @Sendable (String) -> Double? = { line in
            guard line.contains("progress ="), let value = line.split(separator: "=").last else { return nil }
            return Double(value.trimmingCharacters(in: CharacterSet(charactersIn: " %\r")))
        }

        progress(.init(stage: "Transcribing…", fraction: 0.1))
        let gpu = await ToolProcess().run(whisper, args, timeout: nil, onErrorLine: { line in
            if let value = percent(line) { progress(.init(stage: "Transcribing…", fraction: 0.1 + 0.62 * value / 100)) }
        })
        try Task.checkCancellation()
        if !gpu.ok {
            let detail = gpu.errorText.lowercased()
            let backend = detail.contains("ggml_metal") || detail.contains("ggml_backend_mtl") || detail.contains("metal buffer")
            guard backend else {
                try checked(gpu, stage: "Transcription failed")
                throw MediaError.failed("Transcription failed.")
            }
            try? FileManager.default.removeItem(at: srt)
            let stage = "Transcribing on CPU…"
            progress(.init(stage: stage, fraction: 0.1))
            let cpu = await ToolProcess().run(whisper, args + ["--no-gpu"], timeout: nil, onErrorLine: { line in
                if let value = percent(line) { progress(.init(stage: stage, fraction: 0.1 + 0.62 * value / 100)) }
            })
            try checked(cpu, stage: "CPU transcription failed")
        }
        guard let text = try? String(contentsOf: srt, encoding: .utf8) else {
            throw MediaError.failed("Whisper did not produce a timestamped transcript.")
        }
        let segments = parseSRT(text)
        guard !segments.isEmpty else {
            throw MediaError.failed("Whisper produced no timestamped transcript. Check the microphone audio.")
        }
        return segments
    }

    private static func checked(_ result: ToolOutput, stage: String) throws {
        try Task.checkCancellation()
        guard result.ok else {
            let detail = result.errorText.split(whereSeparator: \.isNewline).last.map(String.init)
            throw MediaError.failed([stage, detail].compactMap { $0 }.joined(separator: "\n"))
        }
    }

    static func parseSRT(_ input: String) -> [Segment] {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            guard lines.count >= 3, let time = lines[1].components(separatedBy: " --> ").first else { return nil }
            let fields = time.split(whereSeparator: { ":,.".contains($0) }).compactMap { Double($0) }
            guard fields.count == 4 else { return nil }
            let spoken = lines.dropFirst(2).joined(separator: " ")
            guard !spoken.isEmpty else { return nil }
            return Segment(start: fields[0] * 3600 + fields[1] * 60 + fields[2] + fields[3] / 1000, text: spoken)
        }
    }

    private static func readSamples(_ url: URL, width: Int, height: Int) throws -> [Sample] {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var samples: [Sample] = []
        let size = width * height
        while let data = try input.read(upToCount: size), data.count == size {
            try Task.checkCancellation()
            let signature = data.withUnsafeBytes { (pixels: UnsafeRawBufferPointer) in
                var means: [Double] = []
                for y in 0..<12 {
                    let firstY = y * height / 12
                    let lastY = max(firstY + 1, (y + 1) * height / 12)
                    for x in 0..<16 {
                        let firstX = x * width / 16
                        let lastX = (x + 1) * width / 16
                        var sum = 0
                        for row in firstY..<lastY {
                            for col in firstX..<lastX { sum += Int(pixels[row * width + col]) }
                        }
                        means.append(Double(sum) / Double((lastY - firstY) * (lastX - firstX)))
                    }
                }
                return means
            }
            samples.append(Sample(time: Double(samples.count) / 2, signature: signature))
        }
        return samples
    }

    static func selectFrames(_ samples: [Sample], duration: Double, segments: [Segment]) -> [Frame] {
        guard !samples.isEmpty else { return duration > 0 ? [Frame(time: duration / 2, score: 1)] : [] }
        let interval = 2.5
        let threshold = 1.2
        let latest = max(0, duration - 0.1)
        let initial = min(0.5, latest)
        var candidates = [Frame(time: initial, score: 1), Frame(time: max(initial, duration - 0.5), score: 1)]
        func distance(_ left: [Double], _ right: [Double]) -> Double {
            zip(left, right).reduce(0.0) { $0 + abs($1.0 - $1.1) } / Double(left.count)
        }
        for (previous, current) in zip(samples, samples.dropFirst()) {
            let change = distance(previous.signature, current.signature)
            if change >= threshold { candidates.append(Frame(time: min(latest, current.time + 0.5), score: change)) }
        }
        for segment in segments where segment.marker {
            candidates.append(Frame(time: min(latest, max(0.1, segment.start + 0.25)), score: 10_000, marker: true))
        }
        var chosen: [Frame] = []
        for candidate in candidates.sorted(by: { $0.marker == $1.marker ? $0.score > $1.score : $0.marker }) {
            if chosen.count >= 10 { break }
            if chosen.contains(where: { abs($0.time - candidate.time) < interval }) {
                if !candidate.marker { continue }
                chosen.removeAll { abs($0.time - candidate.time) < 1 }
            }
            chosen.append(candidate)
        }
        var selected: [(Frame, [Double])] = []
        for frame in chosen.sorted(by: { $0.time < $1.time }) {
            let sample = samples.min { abs($0.time - frame.time) < abs($1.time - frame.time) }!
            if !frame.marker && selected.contains(where: { distance($0.1, sample.signature) < threshold * 0.45 }) { continue }
            selected.append((frame, sample.signature))
        }
        return selected.map(\.0)
    }

    private static func frameName(_ index: Int) -> String { String(format: "frame-%03d.jpg", index + 1) }

    private static func stamp(_ time: Double) -> String {
        let seconds = max(0, Int(time.rounded(.toNearestOrEven)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private static func writeReport(to folder: URL, video: URL, duration: Double, segments: [Segment], frames: [Frame]) throws {
        func image(_ index: Int, _ frame: Frame) -> String {
            "![Screenshot at \(stamp(frame.time))](frames/\(frameName(index)))"
        }
        var timeline: [String] = []
        let transcript: String
        if segments.isEmpty {
            transcript = "(no narration audio detected)"
            timeline = ["_No narration audio detected. Screenshots were selected from visual changes._", ""]
            for (index, frame) in frames.enumerated() { timeline += [image(index, frame), ""] }
        } else {
            var images: [Int: [String]] = [:]
            for (index, frame) in frames.enumerated() {
                if let nearest = segments.indices.min(by: { abs(segments[$0].start - frame.time) < abs(segments[$1].start - frame.time) }) {
                    images[nearest, default: []] += [image(index, frame), ""]
                }
            }
            func label(_ segment: Segment) -> String { stamp(segment.start) + (segment.marker ? " — MARK" : "") }
            for (index, segment) in segments.enumerated() {
                timeline += ["### \(label(segment))", "", segment.text, ""]
                timeline += images[index, default: []]
            }
            transcript = segments.map { "\(label($0)) \($0.text)" }.joined(separator: "\n")
        }
        let prompt = """
        # Screen Recording Report

        ## Recording

        - Source: `\(video.lastPathComponent)`
        - Duration: \(stamp(duration))
        - Selected screenshots: \(frames.count)

        ## Timeline

        \(timeline.joined(separator: "\n"))## Full Transcript

        \(transcript)

        ## Instructions for Coding Agent

        This recording demonstrates a software behaviour or bug. Use the narration, timestamps, and screenshots as reproduction evidence.

        Understand:

        1. What action I performed
        2. What happened
        3. What I expected to happen

        Then inspect the relevant implementation in the current codebase and determine the cause. Do not assume every visual change is a bug: the narration is the primary source for what is being demonstrated.

        """
        try prompt.write(to: folder.appendingPathComponent("prompt.md"), atomically: true, encoding: .utf8)
        try (transcript + "\n").write(to: folder.appendingPathComponent("transcript.txt"), atomically: true, encoding: .utf8)
    }
}
