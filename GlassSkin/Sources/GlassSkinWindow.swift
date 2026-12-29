import AppKit
import SwiftUI
import TunaKit

/// The Liquid Glass skin. The window is a fixed, see-through canvas; the glass inside grows and shrinks.
final class GlassSkinWindow: MainWindow, ThemeSizedWindow {
    nonisolated static let identifier = "com.delon.tuna.themes.glass"
    static let canvas = NSSize(width: 640, height: 580)

    static func size<Model: ThemeModel>(for model: Model) -> NSSize { canvas }

    required init<Model: ThemeModel>(userState: Model, contentRect: NSRect = NSRect()) {
        super.init(userState: userState, contentRect: NSRect(origin: .zero, size: Self.canvas))
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        appearance = NSAppearance(named: .darkAqua)
        configureThemeHostingView(userState: userState, rootView: SkinView(model: userState)) { point, bounds, _ in
            let scene = userState.scene
            let count = CGFloat(SkinLayout.panes(of: scene).count)
            let width = SkinLayout.trayWidth(tiles: count, style: SkinLayout.style(clear: false))
            let index = Int((point.x - (bounds.midX - width / 2)) / (width / count))
            let roles = SkinLayout.panes(of: scene).map(\.role)
            return roles.isEmpty ? .subject : roles[min(max(index, 0), roles.count - 1)]
        }
        setContentSize(Self.canvas)
    }

    override func position(on screen: NSScreen) {
        positionCentered(on: screen, size: Self.canvas)
    }

    /// Goes up on every show and hide, so a close that was interrupted by reopening can't hide the window.
    private var visit = 0
    private var animates: Bool {
        animationsEnabled && SkinSettings().animations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    override func show(on screen: NSScreen, completion: (() -> Void)? = nil) {
        visit += 1
        position(on: screen)
        if animates { prepareForAppear(effects: [.fade, .scale]) }
        super.show(on: screen, completion: completion)
        if animates { playShowAnimations(effects: [.fade, .scale]) }
    }

    override func hide(completion: (() -> Void)? = nil) {
        hide(animationStyle: .dismiss, completion: completion)
    }

    override func hide(animationStyle: MainWindowHideAnimationStyle, completion: (() -> Void)? = nil) {
        visit += 1
        guard animates, isVisible else { return super.hide(completion: completion) }
        let current = visit
        playHideAnimations(effects: [.fade, .scale]) { [weak self] in
            guard let self, self.visit == current else { completion?(); return }
            self.finishHiding(completion)
        }
    }

    private func finishHiding(_ completion: (() -> Void)?) { super.hide(completion: completion) }
}

enum SkinLayout {
    static func panes(of scene: ThemeScene) -> [ThemePaneScene] {
        scene.panes.filter { $0.role != .target || scene.showsTargetSection }
    }
    static func trayWidth(tiles: CGFloat, style: SkinStyle) -> CGFloat {
        style.tile * tiles + style.gap * (tiles - 1) + style.pad * 2
    }
    static func style(clear: Bool) -> SkinStyle { SkinStyle.style(clear ? 2 : 3) }
}
