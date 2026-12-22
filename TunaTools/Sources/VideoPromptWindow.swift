import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class VideoPromptModel {
    let tools: VideoPromptToolchain
    let notice = ToolNotice()
    var video: URL?
    var info: MediaInfo?
    var destination: URL?
    var report: VideoPromptEngine.Report?
    var progress: VideoPromptProgress?
    var error: String?
    var loading = false
    var running = false
    var stopping = false
    private var inspection: Task<Void, Never>?
    private var generation: Task<Void, Never>?

    init(tools: VideoPromptToolchain) { self.tools = tools }

    func select(_ url: URL) {
        guard !running else { return }
        inspection?.cancel()
        video = url
        info = nil
        error = nil
        report = nil
        progress = nil
        destination = VideoPromptEngine.destination(for: url)
        loading = true
        inspection = Task {
            do {
                let result = try await VideoPromptEngine.inspect(url, using: tools)
                try Task.checkCancellation()
                info = result
            } catch is CancellationError { return }
            catch { self.error = error.localizedDescription }
            loading = false
        }
    }

    func pick() {
        guard !running else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, UTType(filenameExtension: "mkv") ?? .movie, UTType(filenameExtension: "webm") ?? .movie]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { select(url) }
    }

    func generate() {
        guard !running, report == nil, let video, let info, let destination else { return }
        running = true
        stopping = false
        error = nil
        progress = VideoPromptProgress(stage: "Preparing…", fraction: 0)
        generation = Task {
            do {
                report = try await VideoPromptEngine.generate(video: video, info: info, destination: destination, using: tools) { event in
                    Task { @MainActor in
                        guard self.running, !self.stopping else { return }
                        self.progress = event
                    }
                }
            } catch is CancellationError {
                error = "Report generation cancelled."
            } catch {
                self.error = error.localizedDescription
                if FileManager.default.fileExists(atPath: destination.path) {
                    self.destination = VideoPromptEngine.destination(for: video)
                }
            }
            progress = nil
            running = false
            stopping = false
        }
    }

    func cancel() {
        guard running, !stopping else { return }
        stopping = true
        generation?.cancel()
    }

    func openPrompt() {
        if let report { NSWorkspace.shared.open(report.prompt) }
    }

    func reveal() {
        if let report { NSWorkspace.shared.activateFileViewerSelecting([report.folder]) }
    }

    func handle(_ key: ToolKey) -> Bool {
        switch key {
        case .command("o"):
            pick()
        case .command(".") where running:
            cancel()
        case .enter where !running && !loading:
            if report != nil { openPrompt() }
            else if video == nil { pick() }
            else { generate() }
        default:
            return false
        }
        return true
    }
}

struct VideoPromptView: View {
    @Bindable var model: VideoPromptModel
    let close: () -> Void
    private let contentInset: CGFloat = 13

    var body: some View {
        ToolShell(width: 510, notice: model.notice) {
            HStack {
                Text(VideoPromptWindow.title)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !model.running {
                    Button("Choose Video…") { model.pick() }.buttonStyle(.glass)
                }
            }
            .padding(.leading, contentInset)
            VStack(alignment: .leading, spacing: 12) {
                if let video = model.video {
                    HStack(spacing: 12) {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                            GridRow(alignment: .center) {
                                Image(systemName: "film")
                                    .font(.title2).foregroundStyle(.teal)
                                    .frame(width: 32, alignment: .leading)
                                Text(video.lastPathComponent)
                                    .font(.headline).lineLimit(2).truncationMode(.middle)
                            }
                            if let detail = model.info?.length ?? (model.loading ? "Reading video…" : nil) {
                                GridRow {
                                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]).accessibilityHidden(true)
                                    Text(detail).font(.caption).foregroundStyle(.glassSecondary)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        if model.loading { ProgressView().controlSize(.small) }
                    }
                    .padding(contentInset)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
                } else {
                    Text("Choose a screen recording to begin.").foregroundStyle(.glassSecondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let report = model.report {
                        let count = report.frameCount == 1 ? "1 screenshot" : "\(report.frameCount) screenshots"
                        Label("Report ready · \(count)", systemImage: "checkmark.circle.fill")
                            .font(.headline).foregroundStyle(.teal)
                    } else if let progress = model.progress {
                        ProgressView(value: progress.fraction) {
                            Text(model.stopping ? "Stopping…" : progress.stage)
                                .font(.headline)
                                .lineLimit(1)
                        }
                        .tint(.teal)
                    } else if let destination = model.destination, model.info != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Saves next to the recording")
                                .font(.body).foregroundStyle(.glassSecondary)
                            Text((destination.path as NSString).abbreviatingWithTildeInPath)
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .minimumScaleFactor(0.85)
                                .textSelection(.enabled)
                                .help(destination.path)
                        }
                    }
                    if let error = model.error {
                        Label(error, systemImage: "info.circle").font(.callout).foregroundStyle(.orange)
                            .lineLimit(3).help(error).textSelection(.enabled)
                    }
                }
                .padding(.leading, contentInset)
                HStack(spacing: 8) {
                    Spacer()
                    if model.report != nil {
                        Button("Reveal Report") { model.reveal() }.buttonStyle(.glass)
                        Button("Open Prompt") { model.openPrompt() }.buttonStyle(.glassProminent).tint(.teal)
                    } else if model.running {
                        Button("Cancel") { model.cancel() }.buttonStyle(.glass).disabled(model.stopping)
                    } else {
                        Button("Cancel", action: close).buttonStyle(.glass)
                        Button("Generate Report") { model.generate() }
                            .buttonStyle(.glassProminent).tint(.teal).disabled(model.info == nil)
                    }
                }
            }
        }
    }
}

@MainActor enum VideoPromptWindow {
    static let title = "video to prompt"
    private static var window: ToolWindow?
    private static var model: VideoPromptModel?

    static func showFromLauncher(video: URL? = nil, bundle: Bundle = .main) {
        let screen = ToolWindow.launcherScreen
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            let active = model ?? VideoPromptModel(tools: VideoPromptToolchain(bundle: bundle))
            model = active
            if let video, video != active.video { active.select(video) }
            if window == nil {
                window = ToolWindow(title: title,
                    content: VideoPromptView(model: active, close: { window?.window.performClose(nil) }),
                    onKey: { active.handle($0) },
                    onClose: { window = nil; if !active.running { model = nil } })
            }
            window?.show(on: screen)
        }
    }
}
