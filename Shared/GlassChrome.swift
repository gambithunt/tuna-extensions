import AppKit
import SwiftUI

enum GlassChromeMetrics {
    static let radius: CGFloat = 30
}

/// The shared window chrome for every extension window: one sheet of clear
/// Liquid Glass over a thin blur, so the desktop glows through softly without
/// its text or edges competing with the content.
struct GlassChrome<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: GlassChromeMetrics.radius, style: .continuous) }
    private var tint: Color { .black.opacity(colorScheme == .dark ? 0.32 : 0.04) }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            content
                .background {
                    if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) } else { shape.fill(.ultraThinMaterial) }
                }
                .glassEffect(.clear.tint(tint), in: shape)
        }
    }
}

/// Label shades for text on the window glass. The glass is light over a white
/// page, so these are stronger than the system's secondary and tertiary.
extension ShapeStyle where Self == Color {
    static var glassSecondary: Color { glassInk(dark: 0.82, light: 0.64) }
    static var glassTertiary: Color { glassInk(dark: 0.68, light: 0.54) }
    /// Darkens the selected row in every list. The Tuna skin uses the same value.
    static var glassSelection: Color { .black.opacity(0.26) }

    private static func glassInk(dark: CGFloat, light: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: dark) : NSColor(white: 0, alpha: light)
        })
    }
}

enum GlassChromeWindow {
    /// Make the system window draw nothing of its own so the SwiftUI glass
    /// chrome is the entire visible window.
    static func configure(_ window: NSWindow) {
        let hadNonactivating = window.styleMask.contains(.nonactivatingPanel)
        var mask: NSWindow.StyleMask = [.borderless, .fullSizeContentView]
        if window is NSPanel, hadNonactivating { mask.insert(.nonactivatingPanel) }
        window.styleMask = mask
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        applyRoundedContentLayer(to: window)
    }

    /// Keep the AppKit backing view transparent and shaped like the glass
    /// so the borderless window shadow cannot fall back to a rectangular frame.
    static func applyRoundedContentLayer(to window: NSWindow) {
        guard let contentView = window.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        contentView.layer?.cornerRadius = GlassChromeMetrics.radius
        contentView.layer?.cornerCurve = .continuous
        contentView.layer?.masksToBounds = true
        window.invalidateShadow()
    }

    /// Recompute the native shadow after SwiftUI has laid out and displayed its
    /// glass. AppKit otherwise may cache the initial rectangular backing shape.
    @MainActor
    static func invalidateShadow(_ window: NSWindow) {
        applyRoundedContentLayer(to: window)
        window.displayIfNeeded()
        window.invalidateShadow()
        DispatchQueue.main.async {
            guard window.contentView != nil else { return }
            applyRoundedContentLayer(to: window)
            window.displayIfNeeded()
            window.invalidateShadow()
        }
    }

    /// Size the window exactly to the hosting view's fitting size so the window
    /// bounds equal the glass bounds, then center it.
    @MainActor
    static func size(_ window: NSWindow, to hosting: NSViewController) {
        window.contentViewController = hosting
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.view.layoutSubtreeIfNeeded()
        window.setContentSize(hosting.view.fittingSize)
        applyRoundedContentLayer(to: window)
        window.center()
        invalidateShadow(window)
    }
}
