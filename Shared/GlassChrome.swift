import AppKit
import SwiftUI

enum GlassChromeMetrics {
    static let ring: CGFloat = 12
    static let innerRadius: CGFloat = 30
    static var outerRadius: CGFloat { innerRadius + ring }
}

/// The even band between the outer and inner outlines. It leaves the middle
/// empty so the clear glass never sits behind the frosted panel.
struct GlassRing: Shape {
    func path(in rect: CGRect) -> Path {
        let outer = RoundedRectangle(cornerRadius: GlassChromeMetrics.outerRadius, style: .continuous).path(in: rect)
        let inner = RoundedRectangle(cornerRadius: GlassChromeMetrics.innerRadius, style: .continuous)
            .path(in: rect.insetBy(dx: GlassChromeMetrics.ring, dy: GlassChromeMetrics.ring))
        return outer.subtracting(inner)
    }
}

/// The shared window chrome for every extension window: a lightly shaded
/// clear Liquid Glass ring with the same even margin on every side, wrapped concentrically around
/// a slightly darkened frosted panel that keeps the content readable.
struct GlassChrome<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    /// Enough shade to tie the rim to the panel and the dark window outline, while the desktop still bends through it.
    private var ringTint: Color { .black.opacity(colorScheme == .dark ? 0.3 : 0.1) }
    private var panelTint: Color { .black.opacity(colorScheme == .dark ? 0.28 : 0.06) }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            content
                .background {
                    if reduceTransparency {
                        RoundedRectangle(cornerRadius: GlassChromeMetrics.innerRadius, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    }
                }
                .glassEffect(.regular.tint(panelTint), in: RoundedRectangle(cornerRadius: GlassChromeMetrics.innerRadius, style: .continuous))
        }
        .padding(GlassChromeMetrics.ring)
        .background {
            // Outside the container, so the ring's glass can't merge with the panel's.
            if reduceTransparency {
                RoundedRectangle(cornerRadius: GlassChromeMetrics.outerRadius, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Color.clear.glassEffect(.clear.tint(ringTint), in: GlassRing())
            }
        }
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

    /// Keep the AppKit backing view transparent and shaped like the outer glass
    /// so the borderless window shadow cannot fall back to a rectangular frame.
    static func applyRoundedContentLayer(to window: NSWindow) {
        guard let contentView = window.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        contentView.layer?.cornerRadius = GlassChromeMetrics.outerRadius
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
    /// bounds equal the outer glass ring bounds, then center it.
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
