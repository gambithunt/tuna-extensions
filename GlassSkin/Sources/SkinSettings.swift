import SwiftUI

/// Tuna stores theme settings in its own defaults, so changes apply straight away.
/// Keys, choices and defaults must match Info.plist.
struct SkinSettings: DynamicProperty {
    @AppStorage(key("Glass")) private var glass = "frosted"
    @AppStorage(key("Highlight")) private var highlight = "Aurora Waves"
    @AppStorage(key("TopGradient")) private var gradient = Shade.soft.rawValue
    @AppStorage(key("TileDarkness")) private var tile = TileDarkness.half.rawValue
    @AppStorage(key("LiquidReaction")) private var reaction = Liquid.gentle.rawValue
    @AppStorage(key("Animations")) var animations = true

    var style: SkinStyle { SkinLayout.style(clear: glass == "clear") }
    var accent: Accent { Accent.all.first { $0.name == highlight } ?? Accent.all.first { $0.aurora == .waves }! }
    var shade: Shade { Shade(rawValue: gradient) ?? .soft }
    var darkness: TileDarkness { TileDarkness(rawValue: tile) ?? .half }
    var liquid: Liquid { Liquid(rawValue: reaction) ?? .gentle }

    private static func key(_ name: String) -> String { "CatalogSetting.\(GlassSkinWindow.identifier).\(name)" }
}
