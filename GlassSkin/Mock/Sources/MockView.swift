import SwiftUI

struct MockView: View {
    @ObservedObject var state: MockState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scroll: ScrollViewProxy?
    private var motion: Bool { state.animations && !reduceMotion && state.style.duration > 0 }
    var body: some View {
        let style = state.style
        VStack(alignment: .leading, spacing: 0) {
            tray(style)
            resultPanel(style)
                .padding(.leading, style.panelInset)
            if state.caption {
                Text("\(["Current", "Clear", "Frosted", "Compact"][state.variant - 1]) · \(state.variant == 1 ? "Blue" : state.accent.name) · Shade \(state.visibleShade.rawValue) · Tile \(state.darkness.rawValue) · Liquid \(state.liquid.rawValue)\n1–4 look · ←→ color · G shade · D tile · L liquid · Tab move · ↓ results · S motion · H hide")
                    .lineLimit(2)
                    .fixedSize()
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.top, style.panelGap)
            }
            Spacer(minLength: 0)
        }
        .animation(motion ? .spring(response: style.duration * state.slow, dampingFraction: style.animationDamping) : nil, value: state.results)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { if state.backdrop { SampleBackdrop() } }
        .preferredColorScheme(.dark)
        .onChange(of: state.selection) { _, value in scroll?.scrollTo(value, anchor: .center) }
    }
    @ViewBuilder private func tray(_ s: SkinStyle) -> some View {
        let shape = RoundedRectangle(cornerRadius: s.trayRadius, style: .continuous)
        ZStack {
            shape.fill(s.glass == .current ? Color.black.opacity(s.trayOpacity) : Color.clear)
                .glassEffect(s.glass == .frosted ? .regular : .clear, in: shape)
            shape.fill(Shade.gradient(state.visibleShade.tray))
            shape.strokeBorder(LinearGradient(colors: [.clear, .clear, .white.opacity(state.visibleShade.edge)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            // Spacing stays below the gap: resting tiles keep apart, and the highlight joins both as it crosses.
            GlassEffectContainer(spacing: s.gap * 0.75) {
                ZStack(alignment: .leading) {
                    HStack(spacing: s.gap) { tileGlass(0, s); tileGlass(1, s) }
                    if s.glass != .current { highlight(s) }
                }
            }
            .padding(s.pad)
            // Above the glass, not in it: glass bends its own content near the edge and would smear the glow.
            if s.glass != .current, let kind = state.accent.aurora {
                Aurora(kind: kind, cornerRadius: s.tileRadius, moving: motion, position: state.active, liquid: state.liquid, slow: state.slow)
                    .frame(width: s.tile, height: s.tile)
                    .modifier(followActive(s))
                    .frame(width: s.tile * 2 + s.gap, alignment: .leading)
                    .allowsHitTesting(false)
            }
            HStack(spacing: s.gap) { tileContent(0, s); tileContent(1, s) }
                .padding(s.pad)
        }.fixedSize().padding(.bottom, s.panelGap)
    }
    private func highlight(_ s: SkinStyle) -> some View {
        let shape = RoundedRectangle(cornerRadius: s.tileRadius, style: .continuous)
        return Color.clear
            .frame(width: s.tile, height: s.tile)
            .glassEffect(.clear.tint(state.accent.tile(state.darkness)), in: shape)
            .overlay {
                shape.strokeBorder(.white.opacity(s.edgeOpacity), lineWidth: 1)
                    .shadow(color: state.accent.glow.opacity(s.edgeOpacity), radius: s.glow)
            }
            .modifier(followActive(s))
    }
    private func followActive(_ s: SkinStyle) -> FollowActive {
        FollowActive(
            x: CGFloat(state.active) * (s.tile + s.gap),
            animation: motion ? .spring(response: s.duration * state.slow, dampingFraction: s.animationDamping) : nil
        )
    }
    private func tileGlass(_ index: Int, _ s: SkinStyle) -> some View {
        let shape = RoundedRectangle(cornerRadius: s.tileRadius, style: .continuous)
        return shape.fill(s.glass == .current && state.active == index ? s.tileTint : .clear)
            .frame(width: s.tile, height: s.tile)
            .glassEffect(s.glass == .clear ? .clear : .regular, in: shape)
    }
    private func tileContent(_ index: Int, _ s: SkinStyle) -> some View {
        VStack(spacing: 8) {
            if index == 0 {
                Image(systemName: "character.cursor.ibeam").font(.system(size: s.iconSize, weight: .ultraLight))
                Text("Type...").font(.system(size: s.titleSize, weight: .medium))
            }
        }
        .foregroundStyle(.white.opacity(0.85))
        .frame(width: s.tile, height: s.tile)
        .contentShape(Rectangle())
        .onTapGesture { state.active = index }
    }
    private func resultPanel(_ s: SkinStyle) -> some View {
        let shape = RoundedRectangle(cornerRadius: s.panelRadius, style: .continuous)
        return VStack(spacing: 0) {
            HStack {
                Text("200 results").font(.system(size: s.titleSize, weight: .semibold))
                Spacer()
                capsule("sparkles", "⌃S")
                capsule("trophy", "⌃O")
            }.padding(.horizontal, 12).frame(height: s.headerHeight)
            Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(state.rows.indices, id: \.self) { i in
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(state.rows[i].0).font(.system(size: s.titleSize, weight: .semibold))
                                    Text(state.rows[i].1).font(.system(size: s.secondarySize)).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .frame(height: s.row).padding(.horizontal, 12)
                            .background(state.selection == i ? (s.glass == .current ? AnyShapeStyle(Color.blue.opacity(0.2)) : state.accent.row) : AnyShapeStyle(.clear))
                            .id(i)
                        }
                    }
                }
                .onAppear { scroll = proxy; proxy.scrollTo(state.selection, anchor: .top) }
            }
        }
        .frame(width: s.tile * 2 + s.gap + s.pad * 2 - s.panelInset * 2, height: s.panelHeight)
        // The rows keep their full height and the glass grows down over them, so text is revealed, not squashed.
        .frame(height: state.results ? s.panelHeight : 0, alignment: .top)
        .background(.black.opacity(s.panelShade))
        .background(Shade.gradient(state.visibleShade.panel))
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .allowsHitTesting(state.results)
    }
    private func capsule(_ icon: String, _ label: String) -> some View {
        HStack(spacing: 4) { Image(systemName: icon); Text(label) }
            .font(.system(size: 10, weight: .medium)).padding(.horizontal, 7).padding(.vertical, 4)
            .glassEffect(.clear, in: Capsule())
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

private struct SampleBackdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.08, green: 0.1, blue: 0.2), Color(red: 0.35, green: 0.3, blue: 0.42), Color(red: 0.75, green: 0.55, blue: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<28, id: \.self) { Text("Sample text behind the glass, line \($0), to test how readable it is") }
                }
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize()
            }
    }
}
