import SwiftUI
import Charts

@available(macOS 26.0, *)
struct SpeedTestView: View {
    @Bindable var model: SpeedTestModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDetails = false
    @State private var showEngineInfo = false
    private let downColor = Color.teal
    private let upColor = Color.orange
    private var currentColor: Color { model.phase == .upload ? upColor : downColor }
    private var gaugeMaximum: Double { max(1000, ceil((model.activeSpeed ?? 0) / 1000) * 1000) }

    var body: some View {
        GlassChrome {
            VStack(spacing: 0) {
                header
                ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                ZStack {
                    Circle().trim(from: 0, to: 2 / 3)
                        .stroke(.primary.opacity(0.08), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    Circle().trim(from: 0, to: min(2 / 3, (model.activeSpeed ?? 0) / gaugeMaximum * 2 / 3))
                        .stroke(currentColor, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: model.activeSpeed)
                    VStack(spacing: 6) {
                        Label(model.phase == .upload ? "UPLOAD" : "DOWNLOAD", systemImage: model.phase == .upload ? "arrow.up" : "arrow.down")
                            .font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(.glassSecondary)
                        Text(model.activeSpeed.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                            .font(.system(size: 61, weight: .light, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.activeSpeed)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text("Mbps").font(.system(size: 14, weight: .medium)).foregroundStyle(.glassSecondary)
                    }.rotationEffect(.degrees(-150))
                }
                .rotationEffect(.degrees(150))
                .frame(width: 248, height: 248)
                .padding(.top, 28)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(model.phase == .upload ? "Upload" : "Download") speed")
                .accessibilityValue(model.activeSpeed.map { "\($0.formatted()) megabits per second" } ?? "Waiting for measurement")

                status.padding(.top, -25)
                chart.padding(.top, 26)
                metrics.padding(.top, 20)
                footer.padding(.top, 20)
                }
                .opacity(model.shouldShowOoklaSetup ? 0 : 1)
                .allowsHitTesting(!model.shouldShowOoklaSetup)
                .accessibilityHidden(model.shouldShowOoklaSetup)
                if model.shouldShowOoklaSetup {
                    ooklaSetupCard.frame(maxWidth: .infinity, alignment: .leading)
                }
                }
            }
            .padding(.horizontal, 30).padding(.top, 28).padding(.bottom, 26)
        }
        .frame(width: 660)
        .sheet(isPresented: $showDetails) { details }
    }

    private var ooklaSetupCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Set up Ookla Speedtest").font(.system(size: 24, weight: .semibold, design: .rounded))
                Text("Use Ookla’s official CLI for Speedtest. The old speedtest-cli is deprecated.")
                    .font(.system(size: 13)).foregroundStyle(.glassSecondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.needsTerms {
                setupStep(number: 1, title: "Install the official CLI", done: model.officialOoklaPath != nil) { EmptyView() }
                setupStep(number: 2, title: "Accept Ookla’s terms", done: false) {
                    Button("Review terms in Terminal") { openOoklaTerminal(commands: []) }.buttonStyle(.glassProminent).controlSize(.small)
                }
                Text("Run it once yourself so you can read and accept Ookla’s terms.").font(.system(size: 12)).foregroundStyle(.glassSecondary)
            } else {
                setupStep(number: 1, title: "Install the official CLI", done: model.officialOoklaPath != nil) {
                    if model.ooklaHasBrew {
                        let commands = ooklaInstallCommands(hasBrew: true, removeDeprecated: model.ooklaRemoveDeprecated)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(commands.joined(separator: "\n")).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                            HStack {
                                Button("Copy commands") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(commands.joined(separator: "\n"), forType: .string) }.buttonStyle(.glass).controlSize(.small)
                                Button("Open in Terminal") { openOoklaTerminal(commands: commands) }.buttonStyle(.glassProminent).controlSize(.small)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Homebrew isn’t installed, so download the official macOS CLI.").font(.system(size: 12)).foregroundStyle(.glassSecondary)
                            HStack(spacing: 14) { Link("Download Ookla CLI", destination: ooklaDownloadURL); Link("Ookla CLI page", destination: ooklaInfoURL) }
                        }
                    }
                }
                if case .deprecatedOnly = model.ooklaStatus {
                    Label("The old speedtest-cli was found, but it is not compatible. Install the official Ookla CLI.", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                setupStep(number: 2, title: "Accept Ookla’s terms", done: model.ooklaPath != nil) {
                    Button("Review terms in Terminal") { openOoklaTerminal(commands: []) }.buttonStyle(.glass).controlSize(.small)
                }
            }
            setupStep(number: 3, title: "Ready", done: model.ooklaPath != nil) { EmptyView() }
            Button("Choose executable…") { model.selectOokla() }.buttonStyle(.link).font(.system(size: 12))
            Text("Prefer no setup? Press Tab for Apple.").font(.system(size: 11)).foregroundStyle(.glassTertiary)
        }
        .padding(.top, 28).padding(.bottom, 20)
    }

    @ViewBuilder private func setupStep<Content: View>(number: Int, title: String, done: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .glassSecondary).font(.system(size: 17))
            VStack(alignment: .leading, spacing: 9) { Text("\(number). \(title)").font(.system(size: 14, weight: .semibold)); content() }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("speedtest").font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(model.preview ? "DESIGN PREVIEW · SAMPLE DATA" : "A clearer look at your connection.")
                    .font(.system(size: 12)).foregroundStyle(.glassSecondary)
            }
            Spacer()
            Picker("Test engine", selection: Binding(
                get: { model.engine },
                set: { new in if new != model.engine { model.selectEngine(new) } }
            )) {
                ForEach(TestEngine.allCases) { e in Text(e.shortTitle).tag(e) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 148)
            .help("Press Tab to switch engine")
            Button { showEngineInfo.toggle() } label: { Image(systemName: "info.circle").font(.system(size: 15)) }
                .buttonStyle(.plain).foregroundStyle(.glassSecondary).accessibilityLabel("About the test engines")
                .popover(isPresented: $showEngineInfo) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Choose your measurement").font(.headline)
                        Text("Apple measures download, upload, idle latency and responsiveness under load. It’s built into macOS.")
                        Text("Ookla uses the Speedtest server network and streams download, upload, latency and jitter. Install its official CLI and review its terms in Terminal first.")
                        Text("Different servers and methods can produce different results. Run tests one at a time.").foregroundStyle(.glassSecondary)
                        Button("Choose Ookla executable…") { model.selectOokla() }.disabled(model.running)
                    }.font(.system(size: 13)).padding(20).frame(width: 340)
                }
        }
    }

    private var status: some View {
        VStack(spacing: 9) {
            HStack(spacing: 7) {
                if model.running {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: model.hasResults ? "checkmark.circle.fill" : model.phase == .failed ? "exclamationmark.circle" : "network")
                        .foregroundStyle(model.hasResults ? downColor : .glassSecondary)
                }
                Text(model.phase.rawValue).font(.system(size: 13, weight: .medium))
                if model.running || model.hasResults {
                    Text("· \(Int(model.elapsed))s").font(.system(size: 12)).monospacedDigit().foregroundStyle(.glassSecondary)
                }
            }
            if model.running, let progress = model.progress {
                ProgressView(value: progress).tint(currentColor).frame(width: 150)
            }
        }.frame(height: 32)
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("THROUGHPUT").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(.glassSecondary)
                Spacer()
                legend("Download", color: downColor)
                legend("Upload", color: upColor)
            }
            Chart(model.samples) { sample in
                AreaMark(x: .value("Seconds", sample.time), y: .value("Mbps", sample.mbps))
                    .foregroundStyle(by: .value("Direction", sample.direction)).opacity(0.08)
                    .interpolationMethod(.linear)
                LineMark(x: .value("Seconds", sample.time), y: .value("Mbps", sample.mbps))
                    .foregroundStyle(by: .value("Direction", sample.direction)).lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.linear)
            }
            .chartForegroundStyleScale(["Download": downColor, "Upload": upColor])
            .chartLegend(.hidden)
            .chartYScale(domain: 0...model.graphMaximum)
            .chartXScale(domain: 0...max(20, model.samples.last?.time ?? model.elapsed))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4])).foregroundStyle(.primary.opacity(0.09))
                    AxisValueLabel().font(.system(size: 9)).foregroundStyle(.glassSecondary)
                }
            }
            .frame(height: 100)
            .overlay {
                if model.samples.isEmpty {
                    Text(model.running ? "Waiting for the first measurement…" : "Your connection, in real time")
                        .font(.system(size: 12)).foregroundStyle(.glassTertiary)
                }
            }
            .accessibilityLabel("Live download and upload throughput over time, in megabits per second")
        }
    }

    private func legend(_ name: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(name).font(.system(size: 10)).foregroundStyle(.glassSecondary)
        }
    }

    private var metrics: some View {
        HStack(spacing: 0) {
            metric("Download", icon: "arrow.down", value: model.download, unit: "Mbps", tint: downColor)
            Divider().frame(height: 36).opacity(0.6)
            metric("Upload", icon: "arrow.up", value: model.upload, unit: "Mbps", tint: upColor)
            Divider().frame(height: 36).opacity(0.6)
            metric("Idle latency", icon: "waveform.path", value: model.latency, unit: "ms", tint: .glassSecondary)
        }
        .padding(.vertical, 17)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 18))
    }

    private func metric(_ title: String, icon: String, value: Double?, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                    .font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                Text(unit).font(.system(size: 10)).foregroundStyle(.glassSecondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18)
    }

    private var footer: some View {
        VStack(spacing: 16) {
            if let error = model.errorMessage {
                Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.endpoint).font(.system(size: 11, weight: .medium)).lineLimit(1).help(model.endpoint)
                    Text(model.interface).font(.system(size: 10)).foregroundStyle(.glassTertiary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !model.diagnostics.isEmpty || model.hasResults {
                    Button { showDetails = true } label: { Image(systemName: "ellipsis") }
                        .buttonStyle(.glass).controlSize(.large).help("Test details").accessibilityLabel("Test details")
                }
                if model.hasResults {
                    Button { model.copyResults() } label: { Image(systemName: model.copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(.glass).controlSize(.large).help("Copy results").accessibilityLabel("Copy results")
                }
                Button {
                    if model.running { model.stop() } else { model.start() }
                } label: {
                    Label(model.running ? "Stop" : model.hasResults ? "Run again" : "Start test", systemImage: model.running ? "stop.fill" : "arrow.clockwise")
                        .frame(minWidth: 98)
                }
                .buttonStyle(.glassProminent).tint(model.running ? .gray : .teal).controlSize(.large)
                .keyboardShortcut(.return, modifiers: [])
            }
            if !model.running && !model.hasResults {
                Text("Tests use your internet connection and transfer data.")
                    .font(.system(size: 10)).foregroundStyle(.glassTertiary)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Test details").font(.title2).bold()
                Spacer()
                Button("Done") { showDetails = false }.keyboardShortcut(.cancelAction)
            }
            LabeledContent("Engine", value: model.engine.title)
            if let rpm = model.responsiveness { LabeledContent("Responsiveness under load", value: "\(Int(rpm)) RPM") }
            if let jitter = model.jitter { LabeledContent("Jitter", value: "\(jitter.formatted()) ms") }
            if let url = model.resultURL { Link("Open Speedtest result", destination: url) }
            if model.preview { Text("This preview uses sample values to demonstrate the design.").foregroundStyle(.orange) }
            if !model.diagnostics.isEmpty {
                Text("Engine output").font(.headline)
                ScrollView { Text(model.diagnostics).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 230).padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            }
        }.padding(24).frame(width: 560)
    }
}
