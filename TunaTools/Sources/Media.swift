import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Reading a clip

struct MediaInfo: Equatable, Sendable {
    let path: String
    var size: Int64 = 0, duration = 0.0, bitRate = 0.0
    var videoCodec: String?, width = 0, height = 0, fps = 0.0, pixelFormat = "", colour = "", timecode: String?
    var audioCodec: String?, channels = 0, sampleRate = 0, audioBits = 0
    var name: String { (path as NSString).lastPathComponent }
    var hasVideo: Bool { videoCodec != nil }
    var hasAudio: Bool { audioCodec != nil }
    var isTenBit: Bool { pixelFormat.contains("10") || pixelFormat.contains("12") || pixelFormat.contains("16") }
    var depth: String { pixelFormat.contains("12") ? "12-bit" : pixelFormat.contains("16") ? "16-bit" : pixelFormat.contains("10") ? "10-bit" : "8-bit" }
    var chroma: String { pixelFormat.contains("444") ? "4:4:4" : pixelFormat.contains("422") || pixelFormat == "p210le" ? "4:2:2" : pixelFormat.contains("420") || pixelFormat.hasPrefix("p010") ? "4:2:0" : "—" }
    var length: String {
        let total = Int(duration.rounded()), hours = total / 3600, minutes = total / 60 % 60, seconds = total % 60
        return hours > 0 ? "\(hours) h \(minutes) min" : minutes > 0 ? "\(minutes) min \(seconds) s" : String(format: "%.1f s", duration)
    }
    var rate: String { bitRate >= 1e6 ? "\(Int((bitRate / 1e6).rounded())) Mb/s" : "\(Int(bitRate / 1000)) kb/s" }
    var frameRate: String { fps == 0 ? "—" : (abs(fps - fps.rounded()) < 0.001 ? "\(Int(fps.rounded()))" : String(format: "%.3f", fps)) + " fps" }

    var specs: [(String, String)] {
        var rows: [(String, String)] = []
        if let videoCodec { rows += [("Codec", videoCodec), ("Frame size", "\(width) × \(height)"), ("Frame rate", frameRate), ("Colour", colour.isEmpty ? depth : "\(colour), \(depth)")] }
        rows.append(("Data rate", rate))
        if hasVideo { rows.append(("Chroma", chroma)) }
        rows.append(("Audio", audioCodec.map { "\(channels) ch, \(audioBits > 0 ? "\(audioBits)-bit" : $0)" } ?? "None"))
        if hasAudio { rows.append(("Sample rate", String(format: "%g kHz", Double(sampleRate) / 1000))) }
        return rows
    }
    var report: String { ([("File", name), ("Length", length), ("Size", ToolFormat.bytes(size))] + specs + (timecode.map { [("Timecode", $0)] } ?? [])).map { "\($0.0): \($0.1)" }.joined(separator: "\n") }

    static func parse(_ data: Data, path: String) -> MediaInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let streams = root["streams"] as? [[String: Any]] else { return nil }
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) ?? 0 }
        let format = root["format"] as? [String: Any] ?? [:]
        var info = MediaInfo(path: path, size: Int64(number(format["size"])), duration: number(format["duration"]), bitRate: number(format["bit_rate"]))
        func tag(_ owner: [String: Any], _ key: String) -> String? { (owner["tags"] as? [String: Any])?[key] as? String }
        let isPicture: ([String: Any]) -> Bool = { number(($0["disposition"] as? [String: Any])?["attached_pic"]) == 1 }
        if let video = streams.first(where: { $0["codec_type"] as? String == "video" && !isPicture($0) }) {
            let codec = video["codec_name"] as? String ?? "Unknown", profile = video["profile"] as? String
            let names = ["h264": "H.264", "hevc": "HEVC", "av1": "AV1", "mjpeg": "Motion JPEG", "dnxhd": "DNxHD"]
            info.videoCodec = codec == "prores" ? "ProRes " + ["Proxy": "422 Proxy", "LT": "422 LT", "Standard": "422", "HQ": "422 HQ", "4444": "4444", "XQ": "4444 XQ"][profile ?? "", default: profile ?? ""] : names[codec] ?? codec.uppercased()
            info.width = Int(number(video["width"])); info.height = Int(number(video["height"]))
            let ratio = (video["avg_frame_rate"] as? String ?? "").split(separator: "/").compactMap { Double($0) }
            if ratio.count == 2, ratio[1] > 0 { info.fps = ratio[0] / ratio[1] }
            info.pixelFormat = video["pix_fmt"] as? String ?? ""
            let transfer = video["color_transfer"] as? String ?? "", primaries = video["color_primaries"] as? String ?? video["color_space"] as? String ?? ""
            info.colour = transfer == "smpte2084" ? "PQ HDR" : transfer == "arib-std-b67" ? "HLG HDR" : primaries == "bt709" ? "Rec. 709" : primaries.hasPrefix("bt2020") ? "Rec. 2020" : primaries.hasPrefix("smpte43") ? "P3" : ""
            info.timecode = tag(video, "timecode")
        }
        info.timecode = info.timecode ?? tag(format, "timecode") ?? streams.lazy.compactMap { tag($0, "timecode") }.first
        if let audio = streams.first(where: { $0["codec_type"] as? String == "audio" }) {
            let codec = audio["codec_name"] as? String ?? "Unknown"
            info.audioCodec = codec.hasPrefix("pcm") ? "PCM" : codec.uppercased()
            info.channels = Int(number(audio["channels"])); info.sampleRate = Int(number(audio["sample_rate"]))
            info.audioBits = Int(max(number(audio["bits_per_raw_sample"]), number(audio["bits_per_sample"])))
        }
        return info.hasVideo || info.hasAudio ? info : nil
    }
}

// MARK: - Making something from it

enum MediaOutput: Int, CaseIterable, Sendable {
    case proxy, preview, hevc, audio
    var title: String { ["Editing proxy", "Small preview", "High quality, smaller", "Audio only"][rawValue] }
    var detail: String { ["ProRes Proxy, up to 1080p", "H.264, up to 1080p", "HEVC, full size", "WAV, 24-bit"][rawValue] }
    var suffix: String { ["_proxy", "_preview", "_hevc", "_audio"][rawValue] }
    var fileExtension: String { ["mov", "mp4", "mov", "wav"][rawValue] }

    func works(with info: MediaInfo) -> Bool { self == .audio ? info.hasAudio : info.hasVideo }

    func estimate(_ info: MediaInfo) -> Int64 {
        let fps = info.fps > 0 ? info.fps : 25
        let pixels = Double(max(info.width * info.height, 1)), scaled = min(pixels, 1920 * 1080) / (1920 * 1080)
        let audio = info.hasAudio ? Double(max(info.sampleRate, 48000) * max(info.channels, 1)) : 0
        let bits: Double = switch self {
        case .proxy: 45e6 * scaled * fps / 25 + audio * 24
        case .preview: 10e6 + (info.hasAudio ? 192e3 : 0)
        case .hevc: Double(hevcBitRate(info)) + (info.hasAudio ? 256e3 : 0)
        case .audio: audio * 24
        }
        return Int64(bits * info.duration / 8)
    }
    /// 40 Mb/s for UHD at 25 fps, scaled to the clip and never above the original.
    private func hevcBitRate(_ info: MediaInfo) -> Int {
        let target = 40e6 * Double(info.width * info.height) / (3840 * 2160) * max(info.fps, 25) / 25
        return Int(min(max(target, 4e6), info.bitRate > 0 ? max(info.bitRate, 1e6) : target))
    }

    func arguments(_ info: MediaInfo, to output: String) -> [String] {
        let fit = "scale='if(gte(iw,ih),min(1920,iw),-2)':'if(gte(iw,ih),-2,min(1920,ih))'"
        var list = ["-hide_banner", "-v", "error", "-nostdin", "-n", "-progress", "pipe:1", "-nostats", "-i", "file:" + info.path]
        if self == .audio { list += ["-map", "0:a:0", "-vn", "-c:a", "pcm_s24le"] }
        else { list += ["-map", "0:V:0", "-map", "0:a?", "-map_metadata", "0"] }
        switch self {
        case .proxy: list += ["-vf", fit, "-c:v", "prores_videotoolbox", "-profile:v", "proxy", "-c:a", "pcm_s24le"]
        case .preview: list += ["-vf", fit + ",format=yuv420p", "-c:v", "h264_videotoolbox", "-b:v", "10M", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
        case .hevc: list += ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2,format=\(info.isTenBit ? "p010le" : "nv12")", "-c:v", "hevc_videotoolbox", "-profile:v", info.isTenBit ? "main10" : "main", "-b:v", "\(hevcBitRate(info))", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "256k"]
        case .audio: break
        }
        if self != .audio, let timecode = info.timecode { list += ["-timecode", timecode] }
        return list + ["file:" + output]
    }

    func destination(_ info: MediaInfo) -> String {
        let folder = (info.path as NSString).deletingLastPathComponent
        let stem = ((info.name as NSString).deletingPathExtension) + suffix
        var candidate = "\(folder)/\(stem).\(fileExtension)", number = 2
        while FileManager.default.fileExists(atPath: candidate) { candidate = "\(folder)/\(stem)-\(number).\(fileExtension)"; number += 1 }
        return candidate
    }
}

enum MediaError: LocalizedError {
    case failed(String)
    var errorDescription: String? { if case .failed(let text) = self { text } else { nil } }
}

enum MediaEngine {
    static func inspect(_ path: String) async throws -> MediaInfo {
        guard let probe = ToolCommand.find("ffprobe") else { throw MediaError.failed("media needs ffmpeg. Install it with: brew install ffmpeg") }
        let result = await ToolCommand.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", "file:" + path], timeout: 20)
        guard result.ok, let info = MediaInfo.parse(result.data, path: path) else { throw MediaError.failed("ffmpeg can’t read \((path as NSString).lastPathComponent). Camera raw such as ARRIRAW and BRAW isn’t supported yet.") }
        return info
    }
    static func thumbnail(_ info: MediaInfo) async -> Data? {
        guard info.hasVideo, let ffmpeg = ToolCommand.find("ffmpeg") else { return nil }
        let result = await ToolCommand.run(ffmpeg, ["-v", "error", "-nostdin", "-ss", String(format: "%.2f", info.duration * 0.1), "-i", "file:" + info.path, "-map", "0:V:0", "-frames:v", "1", "-vf", "scale=640:-2", "-f", "image2pipe", "-c:v", "png", "pipe:1"], timeout: 25)
        return result.ok && !result.data.isEmpty ? result.data : nil
    }
    /// Encodes to a hidden partial file, then renames it. The original is only ever read, and nothing is overwritten.
    static func make(_ output: MediaOutput, from info: MediaInfo, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        guard let ffmpeg = ToolCommand.find("ffmpeg") else { throw MediaError.failed("media needs ffmpeg. Install it with: brew install ffmpeg") }
        let folder = (info.path as NSString).deletingLastPathComponent
        guard FileManager.default.isWritableFile(atPath: folder) else { throw MediaError.failed("This folder is read only, so nothing can be saved next to the original.") }
        let partial = "\(folder)/.tunatools-\(UUID().uuidString).\(output.fileExtension)"
        defer { unlink(partial) }
        let result = await ToolProcess().run(ffmpeg, output.arguments(info, to: partial), timeout: nil, onLine: { line in
            if line.hasPrefix("out_time_us="), let done = Double(line.dropFirst(12)), info.duration > 0 { progress(min(done / 1e6 / info.duration, 1)) }
        })
        try Task.checkCancellation()
        guard result.ok else { throw MediaError.failed(result.errorText.split(whereSeparator: \.isNewline).last.map { "ffmpeg stopped: \($0)" } ?? "ffmpeg stopped early.") }
        let final = output.destination(info)
        try FileManager.default.moveItem(atPath: partial, toPath: final)
        return final
    }
}

// MARK: - Model

@MainActor @Observable final class MediaModel {
    var info: MediaInfo?
    var picture: NSImage?
    var choice = MediaOutput.proxy
    var isLoading = false
    var running = false
    var progress = 0.0
    var message: String?
    var finished: String?
    let notice = ToolNotice()
    private var load: Task<Void, Never>?
    private var encode: Task<Void, Never>?

    func open(_ path: String) {
        guard !running else { message = "Stop the current job before opening another clip."; return }
        load?.cancel()
        info = nil; picture = nil; message = nil; finished = nil; progress = 0; isLoading = true
        load = Task {
            do {
                let next = try await MediaEngine.inspect(path)
                guard !Task.isCancelled else { return }
                info = next
                if !choice.works(with: next) { choice = MediaOutput.allCases.first { $0.works(with: next) } ?? .audio }
                isLoading = false
                let data = await MediaEngine.thumbnail(next)
                if !Task.isCancelled { picture = data.flatMap(NSImage.init(data:)) }
            } catch { if !Task.isCancelled { isLoading = false; message = error.localizedDescription } }
        }
    }
    func pick() {
        guard !running else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audiovisualContent, .movie, .audio, UTType(filenameExtension: "mxf") ?? .movie]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url.path) }
    }
    func choose(_ output: MediaOutput) { if !running, let info, output.works(with: info) { choice = output; finished = nil; message = nil } }
    func toggle() {
        if running { encode?.cancel(); return }
        guard let info, choice.works(with: info) else { return }
        let output = choice
        running = true; progress = 0; message = nil; finished = nil
        encode = Task {
            do {
                let path = try await MediaEngine.make(output, from: info) { value in Task { @MainActor in if self.running { self.progress = value } } }
                finished = path
                notice.show("Finished", output.title, (path as NSString).lastPathComponent)
            } catch is CancellationError { message = "Stopped. The unfinished file was removed." }
            catch { message = error.localizedDescription }
            running = false
        }
    }
    func reveal() { if let path = finished ?? info?.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } }

    func handle(_ key: ToolKey) -> Bool {
        switch key {
        case .command("o"): pick()
        case .command("c"): if let info { notice.copy(info.report, label: "Specs") }
        case .command("r"): reveal()
        case .command("."): if running { toggle() }
        case .enter: if info == nil { pick() } else if !running { toggle() }
        case .left, .right, .up, .down:
            let move = [ToolKey.left: -1, .right: 1, .up: -2, .down: 2][key] ?? 0, next = choice.rawValue + move
            if (key == .left && choice.rawValue % 2 == 0) || (key == .right && choice.rawValue % 2 == 1) { break }
            if let output = MediaOutput(rawValue: next) { choose(output) }
        case .character(let c): guard let n = c.wholeNumberValue, let output = MediaOutput(rawValue: n - 1) else { return false }; choose(output)
        default: return false
        }
        return true
    }
}


// MARK: - View

struct MediaView: View {
    @Bindable var model: MediaModel
    @State private var targeted = false
    var body: some View {
        ToolShell(width: 700, notice: model.notice) {
            ToolHeader(title: "media", subtitle: "Inspect a clip, or make something from it.") {
                Button("Open…") { model.pick() }.buttonStyle(.glass).disabled(model.running).help("⌘O")
                Button("Copy specs", systemImage: "doc.on.doc") { _ = model.handle(.command("c")) }.buttonStyle(.glass).disabled(model.info == nil).help("⌘C")
            }
            VStack(alignment: .leading, spacing: 14) { if let info = model.info { clip(info) } else { empty } }.frame(height: 470, alignment: .top)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            model.open(url.path); return true
        } isTargeted: { targeted = $0 }
    }
    private var empty: some View {
        VStack(spacing: 12) {
            if model.isLoading { ProgressView() } else {
                Image(systemName: "film.stack").font(.system(size: 38)).foregroundStyle(.teal)
                Text("Drop a clip here, or press Return to choose one").font(.system(size: 14, weight: .medium))
                Text(model.message ?? "You can also select a file in Tuna and choose Inspect Media.").font(.caption).foregroundStyle(model.message == nil ? Color.glassSecondary : .orange).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.primary.opacity(targeted ? 0.1 : 0.045), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
    }
    @ViewBuilder private func clip(_ info: MediaInfo) -> some View {
        HStack(spacing: 18) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.35))
                if let picture = model.picture { Image(nsImage: picture).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { Image(systemName: info.hasVideo ? "film" : "waveform").font(.system(size: 34)).foregroundStyle(.glassSecondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
                if let timecode = info.timecode { Text(timecode).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6)).padding(8) }
            }.frame(width: 250, height: 141).clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: info.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(info.path)
                    Text("\(info.length), \(ToolFormat.bytes(info.size))").font(.caption).foregroundStyle(.glassSecondary)
                }
                specs(Array(info.specs.prefix(4)), columns: 2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        if info.specs.count > 4 { specs(Array(info.specs.dropFirst(4)), columns: 4).padding(.horizontal, 16).padding(.vertical, 12).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16)) }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) { ForEach(MediaOutput.allCases, id: \.self) { option($0, info) } }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if let message = model.message { Text(message).foregroundStyle(.orange).lineLimit(2).help(message) }
                else if let finished = model.finished { Label((finished as NSString).lastPathComponent, systemImage: "checkmark.circle.fill").foregroundStyle(.teal).lineLimit(1).truncationMode(.middle) }
                else { Text("Saves next to the original as \((model.choice.destination(info) as NSString).lastPathComponent)").foregroundStyle(.glassSecondary).lineLimit(1).truncationMode(.middle) }
                Spacer()
                Text(model.running ? "\(Int(model.progress * 100))%" : model.finished != nil ? "Done" : "").foregroundStyle(.glassSecondary).monospacedDigit()
            }.font(.caption)
            ProgressView(value: model.finished != nil ? 1 : model.progress).tint(.teal).opacity(model.running || model.finished != nil ? 1 : 0.25)
        }.padding(12).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
        Spacer(minLength: 0)
        HStack(spacing: 8) {
            Text(model.running ? "⌘. stop · Esc close and keep working" : "Arrows or 1–4 choose · ↩ start · ⌘O open · ⌘C copy specs").toolHints()
            Spacer()
            Button("Show in Finder") { model.reveal() }.buttonStyle(.glass)
            Button(model.running ? "Stop" : "Start") { model.toggle() }.buttonStyle(.glassProminent).tint(model.running ? .gray : .teal)
        }
    }
    private func specs(_ rows: [(String, String)], columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns), alignment: .leading, spacing: 9) {
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.0).font(.caption).foregroundStyle(.glassSecondary)
                    Text(row.1).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
    }
    private func option(_ output: MediaOutput, _ info: MediaInfo) -> some View {
        let works = output.works(with: info)
        return HStack(spacing: 10) {
            Text("\(output.rawValue + 1)").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.glassSecondary).frame(width: 18, height: 18).background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) { Text(output.title).font(.system(size: 13, weight: .semibold)); Text(output.detail).font(.caption).foregroundStyle(.glassSecondary) }
            Spacer(minLength: 4)
            Text(works ? "≈ " + ToolFormat.bytes(output.estimate(info)) : "Not available").font(.caption).foregroundStyle(.glassSecondary).monospacedDigit()
        }
        .padding(.horizontal, 12).padding(.vertical, 9).toolRow(selected: output == model.choice).opacity(works ? (model.running && output != model.choice ? 0.5 : 1) : 0.4)
        .onTapGesture { model.choose(output) }
    }
}

@MainActor enum MediaWindow {
    private static var current: ToolWindow?
    private static var model: MediaModel?
    static func showFromLauncher(path: String? = nil) {
        let screen = ToolWindow.launcherScreen
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            // A running job keeps going after the window closes, so reopening shows its progress.
            let active = model ?? MediaModel()
            model = active
            if current == nil {
                current = ToolWindow(title: "media", content: MediaView(model: active), onKey: { active.handle($0) }, onClose: { current = nil; if !active.running { model = nil } })
            }
            if let path { active.open(path) }
            current?.show(on: screen)
        }
    }
}
