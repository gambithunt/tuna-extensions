import SwiftUI
import TunaKit

/// One search tile: the live icon and title, Tuna's text editor, or a dictation meter.
struct PaneTile: View {
    let pane: ThemePaneScene
    let actions: ThemeActionSink
    let style: SkinStyle
    let running: Bool

    var body: some View {
        let object = SearchObjectViewModel(role: pane.role, result: pane.displayResult, input: pane.input,
                                           isActive: pane.isActive, isEnabled: pane.isEnabled, previewDimension: style.iconSize)
        let editor = ThemeTextEditorConfigurationFactory.make(
            pane: pane, actions: actions,
            style: ThemeTextEditorStyle(textContainerInset: NSSize(width: 4, height: 6), contentPadding: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8),
                                        font: .systemFont(ofSize: style.titleSize, weight: .medium), textColor: .labelColor))
        ThemeSearchObjectBox(viewModel: object, textEditor: editor) { object in
            if let status = pane.dictationState?.paneStatus {
                DictationMeter(status: status, style: style)
            } else {
                content(object)
            }
        }
        .overlay(alignment: .topTrailing) {
            if running {
                ProgressView().controlSize(.small).padding(10)
            } else if let hint = pane.navigationAffordance {
                Image(systemName: hint.systemImageName).font(.system(size: 10, weight: .semibold)).opacity(0.6)
                    .padding(10).accessibilityLabel(hint.accessibilityLabel)
            }
        }
    }

    @ViewBuilder private func content(_ object: SearchObjectViewModel) -> some View {
        let empty = pane.displayResult == nil && pane.stagedResults.isEmpty
        VStack(spacing: 8) {
            if !empty || pane.role == .subject {
                icon
                Text(title(object))
                    .font(.system(size: style.titleSize, weight: .medium))
                    .lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                    .opacity(empty ? 1 : object.textOpacity)
                if let extra = object.solverOverlay {
                    Text(extra).font(.system(size: style.secondarySize)).foregroundStyle(.secondary).lineLimit(1)
                }
            } else if let input = pane.input, !input.isEmpty {
                Text(input).font(.system(size: style.titleSize, weight: .medium)).lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: style.tile, height: style.tile)
    }

    @ViewBuilder private var icon: some View {
        let view = ThemeSearchObjectIconView(result: pane.displayResult, stagedResults: pane.stagedResults, role: pane.role,
                                             maxDimension: style.iconSize + 10, symbolFontWeight: .ultraLight)
            .frame(height: style.iconSize + 10)
        if let url = pane.dragFileURL {
            view.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        } else {
            view
        }
    }

    /// Matched letters are underlined, so it is clear why a result came up.
    private func title(_ object: SearchObjectViewModel) -> AttributedString {
        let text = object.displayText.isEmpty ? "Type..." : object.displayText
        var styled = AttributedString(text)
        guard pane.displayResult != nil else { return styled }
        for range in object.highlightRanges where range.lowerBound >= 0 && range.upperBound < text.count {
            let start = styled.index(styled.startIndex, offsetByCharacters: range.lowerBound)
            let end = styled.index(styled.startIndex, offsetByCharacters: range.upperBound + 1)
            styled[start..<end].underlineStyle = .single
        }
        return styled
    }
}

struct DictationMeter: View {
    let status: ThemeDictationPaneStatus
    let style: SkinStyle
    var body: some View {
        VStack(spacing: 10) {
            switch status {
            case .listening(let level, _): Waveform(level: level, tint: .white)
            case .transcribing: ProgressView().controlSize(.small)
            @unknown default: EmptyView()
            }
            Text(status.placeholderText).font(.system(size: style.titleSize, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 10)
        .frame(width: style.tile, height: style.tile)
    }
}

struct DictationTile: View {
    let state: DictationOverlayState
    let style: SkinStyle
    var body: some View {
        let shown = state.presentation
        VStack(spacing: 8) {
            Waveform(level: shown.level, tint: .white)
            Text(shown.title).font(.system(size: style.titleSize, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
            if let subtitle = shown.subtitle {
                Text(subtitle).font(.system(size: style.secondarySize)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            if let action = shown.postTranscribeAction {
                ThemeDictationActionBadge(action: action, font: .system(size: 10, weight: .medium), horizontalPadding: 7, verticalPadding: 3)
            }
        }
        .padding(.horizontal, 10)
    }
}

struct Waveform: View {
    let level: Double
    let tint: Color
    var body: some View {
        ThemeDictationWaveformView(level: level, tint: tint.opacity(0.85), height: 36, spacing: 4,
                                   style: .init(minHeightFraction: 0.15, barWidthFraction: 0.12))
    }
}

struct ComboTile: View {
    let combo: ComboModePresentationModel?
    let style: SkinStyle
    var body: some View {
        VStack(spacing: 8) {
            if let icon = combo?.icon {
                IconView(source: IconViewSource(from: icon.source), size: style.iconSize + 10, symbolFontWeight: .ultraLight)
            } else if let glyph = combo?.glyph {
                Text(glyph).font(.system(size: style.iconSize, weight: .ultraLight))
            } else {
                Image(systemName: "command").font(.system(size: style.iconSize, weight: .ultraLight))
            }
            Text(combo?.breadcrumbs.map(\.title).joined(separator: " › ").nilIfEmpty ?? "Combo mode")
                .font(.system(size: style.titleSize, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 10)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
