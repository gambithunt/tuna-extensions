import AppKit
import SwiftUI

@MainActor final class MockState: ObservableObject {
    @Published var variant = 3
    @Published var accentIndex = Accent.all.firstIndex { $0.aurora == .waves } ?? 0
    @Published var shade: Shade = .soft
    @Published var darkness: TileDarkness = .half
    @Published var liquid: Liquid = .gentle
    @Published var active = 0
    @Published var results = false
    @Published var selection = 0
    @Published var caption = true
    @Published var animations = true
    /// Test aid: --backdrop draws a sample background, so captures don't depend on the desktop.
    var backdrop = false
    /// Stretches animations for inspection: --slow 8
    var slow = 1.0
    let rows: [(String, String)] = [
        ("Notes — Open", "Notes • Open • just now"), ("Current date — Paste", "4m ago"),
        ("Messages — Open", "22m ago"), ("System Settings — Open", "18h ago"),
        ("Hyperbox — Open", "Recently used"), ("Firefox Developer Edition — Open", "Yesterday"),
        ("Calendar — Open", "Yesterday"), ("Safari — Open", "2d ago"),
        ("Downloads — Open", "3d ago"), ("Terminal — Open", "4d ago"),
        ("Music — Open", "5d ago"), ("Projects — Open", "Last week"),
        ("Weather — Open", "Last week"), ("Reminders — Open", "Last week")
    ]
    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        if let i = arguments.firstIndex(of: "--variant"), arguments.indices.contains(i + 1), let n = Int(arguments[i + 1]), (1...4).contains(n) { variant = n }
        if let i = arguments.firstIndex(of: "--slow"), arguments.indices.contains(i + 1) { slow = Double(arguments[i + 1]) ?? 1 }
        if let i = arguments.firstIndex(of: "--accent"), arguments.indices.contains(i + 1), let n = Accent.all.firstIndex(where: { $0.name.lowercased() == arguments[i + 1].lowercased() }) { accentIndex = n }
        if let i = arguments.firstIndex(of: "--shade"), arguments.indices.contains(i + 1), let value = Shade(rawValue: arguments[i + 1]) { shade = value }
        if let i = arguments.firstIndex(of: "--tile"), arguments.indices.contains(i + 1), let value = TileDarkness(rawValue: arguments[i + 1]) { darkness = value }
        if let i = arguments.firstIndex(of: "--liquid"), arguments.indices.contains(i + 1), let value = Liquid(rawValue: arguments[i + 1]) { liquid = value }
        backdrop = arguments.contains("--backdrop")
        AuroraView.pausesWhenHidden = !backdrop
        results = arguments.contains("--results")
        if let i = arguments.firstIndex(of: "--active"), arguments.indices.contains(i + 1) { active = arguments[i + 1] == "right" ? 1 : 0 }
    }
    var accent: Accent { Accent.all[accentIndex] }
    /// The Current look is the baseline, so it never takes the shade.
    var visibleShade: Shade { variant == 1 ? .off : shade }
    var style: SkinStyle { SkinStyle.style(variant) }
    func key(_ event: NSEvent) {
        switch event.keyCode {
        case 53: if results { results = false } else { NSApp.terminate(nil) }
        case 48: active = 1 - active
        case 125: if !results { results = true; selection = 0 } else { selection = min(selection + 1, rows.count - 1) }
        case 126: if selection == 0 { results = false } else { selection -= 1 }
        case 123: accentIndex = (accentIndex + Accent.all.count - 1) % Accent.all.count
        case 124: accentIndex = (accentIndex + 1) % Accent.all.count
        case 5: shade = Shade.allCases[(Shade.allCases.firstIndex(of: shade)! + 1) % Shade.allCases.count]
        case 2: darkness = TileDarkness.allCases[(TileDarkness.allCases.firstIndex(of: darkness)! + 1) % TileDarkness.allCases.count]
        case 37: liquid = Liquid.allCases[(Liquid.allCases.firstIndex(of: liquid)! + 1) % Liquid.allCases.count]
        case 1: animations.toggle()
        case 4: caption.toggle()
        default: if let n = Int(event.charactersIgnoringModifiers ?? ""), (1...4).contains(n) { variant = n }
        }
    }
}
