import AppKit
import SwiftUI

enum GlassChromeMetrics {
    static let ring: CGFloat = 12
    static let innerRadius: CGFloat = 30
    static var outerRadius: CGFloat { innerRadius + ring }
}

/// The shared frosted-glass window chrome: a frosted outer glass ring with the
/// same even 12pt margin on every side, wrapped concentrically around the
/// frosted inner panel used by speedtest, ports and connection.
struct GlassChrome<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            content
                .background {
                    if reduceTransparency {
                        RoundedRectangle(cornerRadius: GlassChromeMetrics.innerRadius)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    }
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: GlassChromeMetrics.innerRadius))
                .padding(GlassChromeMetrics.ring)
                .background {
                    if reduceTransparency {
                        RoundedRectangle(cornerRadius: GlassChromeMetrics.outerRadius)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    }
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: GlassChromeMetrics.outerRadius))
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
    }

    /// Size the window exactly to the hosting view's fitting size so the window
    /// bounds equal the outer glass ring bounds, then center it.
    @MainActor
    static func size(_ window: NSWindow, to hosting: NSViewController) {
        window.contentViewController = hosting
        hosting.view.layoutSubtreeIfNeeded()
        window.setContentSize(hosting.view.fittingSize)
        window.center()
    }
}
