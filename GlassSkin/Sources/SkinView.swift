import SwiftUI
import TunaKit

struct SkinView<Model: ThemeModel>: View {
    let model: Model
    private let settings = SkinSettings()
    @State private var closing = LastResults()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scene = model.scene
        let style = settings.style
        let motion = settings.animations && scene.animationsEnabled && !reduceMotion
        let look = Look(style: style, accent: settings.accent, shade: settings.shade, darkness: settings.darkness, liquid: settings.liquid, motion: motion)
        let tiles = SkinLayout.panes(of: scene)
        // Every panel below the tray keeps the width of the normal two-tile tray.
        let panelWidth = SkinLayout.trayWidth(tiles: 2, style: style)
        VStack(spacing: style.panelGap) {
            ThemeActivationContentView(activationViewState: scene.activationViewState, comboModeThemeStyle: scene.comboModeThemeStyle) {
                Tray(look: look, count: tiles.count, active: tiles.firstIndex { $0.isActive } ?? 0) { index in
                    PaneTile(pane: tiles[index], actions: model.actions, style: style,
                             running: scene.isInlineActionRunning && tiles[index].role == .action)
                }
            } comboContent: {
                Tray(look: look, count: 1, active: 0) { _ in ComboTile(combo: scene.comboModePresentation, style: style) }
            } dictationContent: { state in
                Tray(look: look, count: 1, active: 0) { _ in DictationTile(state: state, style: style) }
            }
            .overlay(alignment: .top) { status(scene.status).offset(y: -30) }

            if let cheatsheet = scene.comboCheatsheet {
                ThemeComboCheatsheetContentView(scene: cheatsheet)
                    .frame(width: panelWidth, height: style.panelHeight)
                    .modifier(PanelGlass(look: look))
            } else {
                results(scene, look: look, width: panelWidth)
            }
        }
        .animation(look.spring, value: scene.resultsVisible)
        .animation(look.spring, value: tiles.count)
        .padding(.top, 36)
        .frame(width: GlassSkinWindow.canvas.width, height: GlassSkinWindow.canvas.height, alignment: .top)
        .preferredColorScheme(.dark)
    }

    /// The rows keep their full height and the glass grows down over them, so text is revealed, not squashed.
    @ViewBuilder private func results(_ scene: ThemeScene, look: Look, width: CGFloat) -> some View {
        let open = scene.resultsVisible && scene.results != nil
        if let shown = closing.update(scene.results, open: open, width: width - Look.panelInset * 2) {
            ResultsView(scene: shown, actions: model.actions, style: look.resultsStyle(width: width, count: shown.items.count))
                .frame(width: width, height: look.style.panelHeight)
                .frame(height: open ? look.style.panelHeight : 0, alignment: .top)
                .modifier(PanelGlass(look: look))
                .opacity(open ? 1 : 0)
                .allowsHitTesting(open)
                .accessibilityHidden(!open)
        }
    }

    @ViewBuilder private func status(_ status: ThemeStatusScene) -> some View {
        if status.showsCatalogScanIndicator || status.showsTasksIndicator || status.showsUpdateIndicator {
            HStack(spacing: 8) {
                if status.showsCatalogScanIndicator { ThemeCatalogScanIndicator() }
                ThemeStatusIndicators(showsTasksIndicator: status.showsTasksIndicator, showsUpdateIndicator: status.showsUpdateIndicator)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10).frame(height: 24)
            .background(.black.opacity(0.35), in: .capsule)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
        }
    }
}

/// Keeps the last results on screen while the panel closes over them.
@MainActor private final class LastResults {
    private var scene: ThemeResultsScene?
    func update(_ new: ThemeResultsScene?, open: Bool, width: CGFloat) -> ThemeResultsScene? {
        if var new {
            new.gridConfiguration = new.gridConfiguration.fitting(width: width)
            scene = new
        }
        if !open { scene?.moreMenuRequest = nil }
        return scene
    }
}

private extension CatalogGridConfiguration {
    /// Shrinks the cells until every column fits. The column count stays, because Tuna's arrow keys rely on it.
    func fitting(width: CGFloat) -> CatalogGridConfiguration {
        let count = CGFloat(max(columns, 1))
        let cell = ((width - padding * 2 - spacing * (count - 1)) / count).rounded(.down)
        guard cell > 0, cell < minimumCellSize else { return self }
        return CatalogGridConfiguration(columns: columns, minimumCellSize: cell, maximumCellSize: cell,
                                        spacing: spacing, padding: padding, cellPadding: min(cellPadding, 3))
    }
}

/// The chosen options, resolved once per update.
struct Look {
    let style: SkinStyle
    let accent: Accent
    let shade: Shade
    let darkness: TileDarkness
    let liquid: Liquid
    let motion: Bool
    static let panelInset: CGFloat = 6
    var spring: Animation? { motion ? .spring(response: style.duration, dampingFraction: style.animationDamping) : nil }

    func resultsStyle(width: CGFloat, count: Int) -> ResultsViewStyle {
        let inset = Self.panelInset
        // When macOS always shows scroll bars, one takes width from a list that scrolls. Without this the
        // selected row runs under it and loses its rounded end.
        let scrolls = CGFloat(count) * style.row > style.panelHeight - style.headerHeight - inset * 2
        let scrollBar = scrolls && NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let rowPadding: CGFloat = 3
        let fill = accent.row
        let row = ResultRowStyle(
            contentPadding: rowPadding, cornerRadius: 8,
            // The skin paints its own selection, so aurora highlights can use their colours here too.
            selectionHighlight: ResultSelectionHighlight(tint: .clear, border: .clear, borderWidth: 0, style: .fill),
            fonts: ResultRowFonts(title: .system(size: style.titleSize, weight: .semibold), titleHighlight: .system(size: style.titleSize, weight: .bold), detail: .system(size: style.secondarySize)),
            leadingDecoration: { context in
                AnyView(Color.clear.frame(width: 0, height: 0).background(alignment: .leading) {
                    if context.isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill)
                            .frame(width: width - inset * 2 - scrollBar, height: style.row)
                            .offset(x: -rowPadding)
                    }
                })
            })
        return ResultsViewStyle(headerPadding: EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12),
                                contentPadding: EdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset), rowStyle: row)
    }
}

struct PanelGlass: ViewModifier {
    let look: Look
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: look.style.panelRadius, style: .continuous)
        content
            .background(.black.opacity(look.style.panelShade))
            .background(Shade.gradient(look.shade.panel))
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
    }
}

/// The glass tray: resting tiles, the highlight that flows between them, and the aurora on top.
struct Tray<Tile: View>: View {
    let look: Look
    let count: Int
    let active: Int
    @ViewBuilder let tile: (Int) -> Tile

    var body: some View {
        let s = look.style
        let shape = RoundedRectangle(cornerRadius: s.trayRadius, style: .continuous)
        ZStack {
            Color.clear.glassEffect(s.glass == .frosted ? .regular : .clear, in: shape)
            shape.fill(Shade.gradient(look.shade.tray))
            shape.strokeBorder(LinearGradient(colors: [.clear, .clear, .white.opacity(look.shade.edge)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            // Spacing stays below the gap: resting tiles keep apart, and the highlight joins both as it crosses.
            GlassEffectContainer(spacing: s.gap * 0.75) {
                ZStack(alignment: .leading) {
                    HStack(spacing: s.gap) { ForEach(0..<count, id: \.self) { _ in restingTile } }
                    highlight
                }
            }
            .padding(s.pad)
            // Above the glass, not in it: glass bends its own content near the edge and would smear the glow.
            if let kind = look.accent.aurora {
                Aurora(kind: kind, cornerRadius: s.tileRadius, moving: look.motion, position: active, liquid: look.liquid)
                    .frame(width: s.tile, height: s.tile)
                    .modifier(follow)
                    .frame(width: SkinLayout.trayWidth(tiles: CGFloat(count), style: s) - s.pad * 2, alignment: .leading)
                    .allowsHitTesting(false)
            }
            HStack(spacing: s.gap) {
                ForEach(0..<count, id: \.self) { tile($0).frame(width: s.tile, height: s.tile) }
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(s.pad)
        }
        .fixedSize()
    }

    private var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: look.style.tileRadius, style: .continuous) }
    private var follow: FollowActive { FollowActive(x: CGFloat(active) * (look.style.tile + look.style.gap), animation: look.spring) }

    private var restingTile: some View {
        Color.clear
            .frame(width: look.style.tile, height: look.style.tile)
            .glassEffect(look.style.glass == .clear ? .clear : .regular, in: tileShape)
    }

    private var highlight: some View {
        Color.clear
            .frame(width: look.style.tile, height: look.style.tile)
            .glassEffect(.clear.tint(look.accent.tile(look.darkness)), in: tileShape)
            .overlay {
                tileShape.strokeBorder(.white.opacity(look.style.edgeOpacity), lineWidth: 1)
                    .shadow(color: look.accent.glow.opacity(look.style.edgeOpacity), radius: look.style.glow)
            }
            .modifier(follow)
    }
}

/// Keeps the glass highlight and the aurora on the same path as the active tile changes.
private struct FollowActive: ViewModifier {
    let x: CGFloat
    let animation: Animation?
    func body(content: Content) -> some View {
        content.offset(x: x).animation(animation, value: x)
    }
}
