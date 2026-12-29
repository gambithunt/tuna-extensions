import SwiftUI

/// The highlight colour. Strength varies because pale colours wash out and strong ones turn solid at the same opacity.
struct Accent {
    let name: String
    let color: Color
    let glow: Color
    let strength: Double
    var aurora: Aurora.Kind?
    func tile(_ darkness: TileDarkness) -> Color { color.opacity(aurora == nil ? strength : strength * darkness.scale) }
    var row: AnyShapeStyle {
        if aurora == nil { return AnyShapeStyle(color.opacity(strength * 0.8)) }
        return AnyShapeStyle(LinearGradient(colors: AuroraStyle.wheel.dropLast().map { Color(nsColor: $0).opacity(0.15) }, startPoint: .leading, endPoint: .trailing))
    }
    static let all: [Accent] = [
        .init(name: "Blue", color: .blue, glow: .cyan, strength: 0.25),
        .init(name: "Ice", color: Color(red: 0.55, green: 0.85, blue: 1), glow: .white, strength: 0.24),
        .init(name: "Teal", color: Color(red: 0.1, green: 0.75, blue: 0.7), glow: .mint, strength: 0.26),
        .init(name: "Green", color: Color(red: 0.25, green: 0.8, blue: 0.4), glow: .green, strength: 0.24),
        .init(name: "Amber", color: Color(red: 1, green: 0.62, blue: 0.15), glow: .orange, strength: 0.26),
        .init(name: "Rose", color: Color(red: 1, green: 0.32, blue: 0.48), glow: .pink, strength: 0.26),
        .init(name: "Violet", color: Color(red: 0.56, green: 0.36, blue: 1), glow: .purple, strength: 0.3),
        .init(name: "Graphite", color: .white, glow: .white, strength: 0.16),
        .init(name: "Aurora", color: .black, glow: .purple, strength: 0.45, aurora: .ribbons),
        .init(name: "Aurora Edge", color: .black, glow: .indigo, strength: 0.45, aurora: .edge),
        .init(name: "Aurora Waves", color: .black, glow: .indigo, strength: 0.45, aurora: .waves),
        .init(name: "Aurora Pixel", color: .black, glow: .indigo, strength: 0.45, aurora: .pixels)
    ]
}

enum AuroraStyle {
    struct Ribbon {
        let color: NSColor
        let alpha: CGFloat
        /// Size and path are fractions of the tile; y = 0 is the bottom edge.
        let width: CGFloat
        let height: CGFloat
        let from: CGPoint
        let to: CGPoint
        let seconds: Double
    }
    private static let teal = NSColor(srgbRed: 0.2, green: 0.9, blue: 0.8, alpha: 1)
    private static let blue = NSColor(srgbRed: 0.25, green: 0.5, blue: 1, alpha: 1)
    private static let violet = NSColor(srgbRed: 0.6, green: 0.35, blue: 1, alpha: 1)
    private static let pink = NSColor(srgbRed: 1, green: 0.4, blue: 0.7, alpha: 1)
    private static let gold = NSColor(srgbRed: 1, green: 0.8, blue: 0.4, alpha: 1)
    static let ribbons: [Ribbon] = [
        .init(color: blue, alpha: 0.6, width: 1.7, height: 1.1, from: CGPoint(x: 0.2, y: 0.1), to: CGPoint(x: 0.75, y: 0.2), seconds: 13),
        .init(color: violet, alpha: 0.55, width: 1.3, height: 1.2, from: CGPoint(x: 0.95, y: 0.35), to: CGPoint(x: 0.5, y: 0.05), seconds: 11),
        .init(color: teal, alpha: 0.5, width: 1.2, height: 0.9, from: CGPoint(x: 0, y: 0.45), to: CGPoint(x: 0.35, y: 0.05), seconds: 9),
        .init(color: pink, alpha: 0.42, width: 1.0, height: 0.7, from: CGPoint(x: 0.7, y: 0), to: CGPoint(x: 1, y: 0.4), seconds: 10),
        .init(color: gold, alpha: 0.25, width: 0.8, height: 0.5, from: CGPoint(x: 0.4, y: 0), to: CGPoint(x: 0.85, y: 0.05), seconds: 14)
    ]
    /// Starts and ends on the same colour, so the wheel has no seam.
    static let wheel = [teal, blue, violet, pink, gold, teal]
    static let turnSeconds = 12.0
    struct Wave {
        let color: NSColor
        /// Fractions of the tile. Level plus swell stays under a third, with room for the tilt.
        let level: CGFloat
        let swell: CGFloat
        let length: CGFloat
        let phase: CGFloat
        let seconds: Double
        let leftward: Bool
    }
    /// Back to front, tallest first.
    static let waves: [Wave] = [
        .init(color: violet, level: 0.235, swell: 0.045, length: 1.5, phase: 0.4, seconds: 13, leftward: true),
        .init(color: blue, level: 0.19, swell: 0.045, length: 1.2, phase: 1.9, seconds: 11, leftward: false),
        .init(color: teal, level: 0.145, swell: 0.04, length: 1.35, phase: 3.1, seconds: 9.5, leftward: true),
        .init(color: gold, level: 0.1, swell: 0.035, length: 1.0, phase: 4.4, seconds: 10, leftward: false),
        .init(color: pink, level: 0.06, swell: 0.03, length: 1.15, phase: 5.2, seconds: 8, leftward: true)
    ]
    /// Opacity just under the edge, and what is left of it at the bottom of the fade.
    static let waveFill: CGFloat = 0.6
    static let waveFloor: CGFloat = 0.02
    /// Length of the fade as a fraction of the tile: about two layers deep, so each dissolves into the next.
    static let waveFade: CGFloat = 0.095
    static let waveScale: CGFloat = 2
    static let waveEdge = 0.85
    static let pixel: CGFloat = 4
    /// How far each layer lags and how long it takes to creep back. Small differences let the layers separate.
    static let weights: [(reach: CGFloat, settle: Double)] = [(1, 3), (0.85, 2.7), (1.1, 2.5), (1.2, 2.3), (1.3, 2.1)]
    /// Time to reach the furthest point, relative to the time spent returning.
    static let lagRise = 0.3
    /// Edge glow opacity at the border, and the distance in points over which it fades.
    static let edgePeak = 0.8
    static let edgeFade = 5.5
    static let edgeDepth = 30
}

/// How far the aurora lags when the active tile changes: reach is a fraction of the tile, tilt is in radians.
enum Liquid: String, CaseIterable {
    case gentle, medium, off
    var reach: CGFloat {
        switch self {
        case .off: 0
        case .gentle: 0.1
        case .medium: 0.18
        }
    }
    var tilt: CGFloat { reach * 0.45 }
}

/// How dark the glass inside the active tile is behind an aurora.
enum TileDarkness: String, CaseIterable {
    case full, half, clear
    var scale: Double {
        switch self {
        case .full: 1
        case .half: 0.5
        case .clear: 0
        }
    }
}

/// Siri-like darkening from the top: black opacity at the top, middle and bottom.
enum Shade: String, CaseIterable {
    case off, soft, deep
    var tray: [Double] {
        switch self {
        case .off: [0, 0, 0]
        case .soft: [0.5, 0.3, 0.08]
        case .deep: [0.92, 0.6, 0.2]
        }
    }
    var panel: [Double] {
        switch self {
        case .off: [0, 0, 0]
        case .soft: [0.3, 0.2, 0.1]
        case .deep: [0.6, 0.45, 0.25]
        }
    }
    var edge: Double { self == .off ? 0 : 0.5 }
    static func gradient(_ stops: [Double]) -> LinearGradient {
        LinearGradient(colors: stops.map { .black.opacity($0) }, startPoint: .top, endPoint: .bottom)
    }
}

struct SkinStyle {
    enum Glass { case current, clear, frosted }
    let tile: CGFloat
    let gap: CGFloat
    let pad: CGFloat
    let tileRadius: CGFloat
    let trayRadius: CGFloat
    let row: CGFloat
    let panelRadius: CGFloat
    let panelGap: CGFloat
    let glass: Glass
    let duration: Double
    let trayOpacity: Double
    let tileTint: Color
    let edgeOpacity: Double
    let glow: Double
    let panelInset: CGFloat
    let panelShade: Double
    let titleSize: CGFloat
    let secondarySize: CGFloat
    let iconSize: CGFloat
    let headerHeight: CGFloat
    let panelHeight: CGFloat
    let animationDamping: Double
    static func style(_ n: Int) -> SkinStyle {
        switch n {
        case 1: return .init(tile: 200, gap: 16, pad: 16, tileRadius: 26, trayRadius: 32, row: 52, panelRadius: 14, panelGap: 16, glass: .current, duration: 0, trayOpacity: 0.34, tileTint: Color(red: 0.25, green: 0.39, blue: 0.53), edgeOpacity: 0.42, glow: 8, panelInset: 20, panelShade: 0.45, titleSize: 14, secondarySize: 12, iconSize: 76, headerHeight: 36, panelHeight: 360, animationDamping: 0.8)
        case 3: return .init(tile: 150, gap: 16, pad: 12, tileRadius: 24, trayRadius: 28, row: 42, panelRadius: 14, panelGap: 16, glass: .frosted, duration: 0.23, trayOpacity: 0, tileTint: .blue.opacity(0.25), edgeOpacity: 0.42, glow: 8, panelInset: 0, panelShade: 0.2, titleSize: 13, secondarySize: 11, iconSize: 54, headerHeight: 34, panelHeight: 310, animationDamping: 0.78)
        case 4: return .init(tile: 124, gap: 16, pad: 12, tileRadius: 22, trayRadius: 26, row: 38, panelRadius: 14, panelGap: 16, glass: .clear, duration: 0.23, trayOpacity: 0, tileTint: .blue.opacity(0.25), edgeOpacity: 0.42, glow: 8, panelInset: 0, panelShade: 0.2, titleSize: 13, secondarySize: 11, iconSize: 44, headerHeight: 32, panelHeight: 300, animationDamping: 0.78)
        default: return .init(tile: 150, gap: 16, pad: 12, tileRadius: 24, trayRadius: 28, row: 42, panelRadius: 14, panelGap: 16, glass: .clear, duration: 0.23, trayOpacity: 0, tileTint: .blue.opacity(0.25), edgeOpacity: 0.42, glow: 8, panelInset: 0, panelShade: 0.2, titleSize: 13, secondarySize: 11, iconSize: 54, headerHeight: 34, panelHeight: 310, animationDamping: 0.78)
        }
    }
}
