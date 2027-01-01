import AppKit
import SwiftUI

/// Drifting Siri-style colour for the active tile. Core Animation runs the movement in the
/// render server, so the app itself does no work per frame.
struct Aurora: NSViewRepresentable {
    enum Kind { case ribbons, edge, waves, pixels }
    let kind: Kind
    let cornerRadius: CGFloat
    let moving: Bool
    /// Which tile the aurora is on: a change makes the colour lag behind.
    let position: Int
    let liquid: Liquid
    var slow = 1.0

    func makeNSView(context: Context) -> AuroraView { AuroraView() }
    func updateNSView(_ view: AuroraView, context: Context) {
        view.configure(kind: kind, cornerRadius: cornerRadius, moving: moving)
        view.move(to: position, liquid: liquid, slow: slow)
    }
}

final class AuroraView: NSView {
    private struct Built: Equatable {
        var kind: Aurora.Kind
        var cornerRadius: CGFloat
        var size: CGSize
    }

    /// Test captures turn this off, because their window may be on another space.
    static var pausesWhenHidden = true

    private let content = CALayer()
    private var kind = Aurora.Kind.ribbons
    private var cornerRadius: CGFloat = 0
    private var moving = true
    private var built: Built?
    private var position: Int?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(content)
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(kind: Aurora.Kind, cornerRadius: CGFloat, moving: Bool) {
        self.kind = kind
        self.cornerRadius = cornerRadius
        self.moving = moving
        needsLayout = true
        updatePlayback()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        center.addObserver(self, selector: #selector(updatePlayback), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        updatePlayback()
    }

    /// Freezes the layer clock instead of removing animations, so it resumes from the same spot.
    @objc private func updatePlayback() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        let play = moving && (visible || !Self.pausesWhenHidden)
        if play, content.speed == 0 {
            let paused = content.timeOffset
            content.speed = 1
            content.timeOffset = 0
            content.beginTime = 0
            content.beginTime = content.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else if !play, content.speed != 0 {
            content.timeOffset = content.convertTime(CACurrentMediaTime(), from: nil)
            content.speed = 0
        }
    }

    override func layout() {
        super.layout()
        let wanted = Built(kind: kind, cornerRadius: cornerRadius, size: bounds.size)
        // Moving between tiles also triggers layout: rebuild only on a real change, or the drift would jump.
        guard wanted != built, bounds.width > 0 else { return }
        built = wanted
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = cornerRadius
        content.frame = bounds
        content.mask = nil
        content.sublayers?.forEach { $0.removeFromSuperlayer() }
        switch kind {
        case .ribbons: buildRibbons()
        case .edge: buildEdge()
        case .waves: buildWaves(pixel: nil)
        case .pixels: buildWaves(pixel: AuroraStyle.pixel)
        }
        CATransaction.commit()
    }

    /// The tile moves rigidly; its colour is thick and lags behind, then creeps back without overshooting.
    func move(to newPosition: Int, liquid: Liquid, slow: Double) {
        defer { position = newPosition }
        guard let position, position != newPosition, moving, liquid != .off else { return }
        let direction: CGFloat = newPosition > position ? 1 : -1
        let side = bounds.width
        for (index, layer) in (content.sublayers ?? []).enumerated() {
            let weight = AuroraStyle.weights[index % AuroraStyle.weights.count]
            let reach = side * liquid.reach * weight.reach
            let settle = weight.settle * slow
            // Tilting would slope the pixel steps, so that version lags further instead, in whole pixels.
            let pixel = kind == .pixels ? AuroraStyle.pixel : nil
            lag(layer, "position.x", settle: settle, by: -direction * reach * (pixel == nil ? 1 : 1.8), snap: pixel)
            switch kind {
            case .ribbons, .edge:
                lag(layer, "position.y", settle: settle, by: reach * 0.25)
            case .pixels: break
            case .waves:
                // The surface tips up against the trailing wall.
                lag(layer, "transform.rotation.z", settle: settle, by: -direction * liquid.tilt * weight.reach)
            }
        }
    }

    /// Adds a one-way lag on top of the drift. It starts and ends at zero, so nothing jumps, and quick
    /// repeated moves simply add up.
    private func lag(_ layer: CALayer, _ keyPath: String, settle: Double, by amount: CGFloat, snap: CGFloat? = nil) {
        let steps = 90
        let rise = AuroraStyle.lagRise
        let shape = (0...steps).map { step -> Double in
            let progress = Double(step) / Double(steps)
            return (exp(-progress * 5) - exp(-progress * 5 / rise)) * (1 - progress)
        }
        let peak = shape.max() ?? 1
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = shape.map { value -> CGFloat in
            let offset = amount * CGFloat(value / peak)
            guard let snap else { return offset }
            return (offset / snap).rounded() * snap
        }
        if snap != nil { animation.calculationMode = .discrete }
        animation.duration = settle
        animation.isAdditive = true
        layer.add(animation, forKey: nil)
    }

    /// See-through layers with a fine bright edge, each scrolling by exactly one wavelength so it loops unseen.
    private func buildWaves(pixel: CGFloat?) {
        let side = bounds.width
        for (index, wave) in AuroraStyle.waves.enumerated() {
            let holder = CALayer()
            holder.bounds = bounds
            holder.anchorPoint = CGPoint(x: 0.5, y: 0)
            holder.position = CGPoint(x: side / 2, y: 0)

            var length = side * wave.length
            if let pixel { length = (length / pixel).rounded() * pixel }
            // Spare width covers one wavelength of scroll plus the lag; spare depth covers the tilt.
            let area = CGRect(x: -side * 0.5, y: -side * 0.1, width: side * 2 + length, height: side * 0.5).integral
            let scroller = CALayer()
            scroller.anchorPoint = .zero
            scroller.bounds = CGRect(origin: .zero, size: area.size)
            scroller.position = area.origin
            scroller.contentsScale = AuroraStyle.waveScale
            scroller.contents = waveImage(index, length: length, area: area, pixel: pixel)
            holder.addSublayer(scroller)

            let scroll = CAKeyframeAnimation(keyPath: "position.x")
            let travel = (wave.leftward ? [0, -length] : [-length, 0]).map { $0 + area.minX }
            if let pixel {
                let count = Int(length / pixel)
                scroll.values = (0..<count).map { travel[0] + (travel[1] - travel[0]) * CGFloat($0) / CGFloat(count) }
                scroll.calculationMode = .discrete
            } else {
                scroll.values = travel
            }
            scroll.duration = wave.seconds
            scroll.repeatCount = .infinity
            scroller.add(scroll, forKey: "scroll")
            content.addSublayer(holder)
        }
    }

    private struct WaveKey: Hashable {
        let index: Int
        let side: CGFloat
        let pixel: CGFloat?
    }

    /// Finished wave pictures. Tuna replaces the whole tray for dictation and combos, and each new tray
    /// needs the same five pictures again.
    private static var waveImages: [WaveKey: CGImage] = [:]

    /// Draws a wave once, so only a finished picture moves. Each column fades down from its own height,
    /// which keeps the colour equally strong under peaks and dips.
    private func waveImage(_ index: Int, length: CGFloat, area: CGRect, pixel: CGFloat?) -> CGImage? {
        let key = WaveKey(index: index, side: bounds.width, pixel: pixel)
        if let image = Self.waveImages[key] { return image }
        // Only one size is on screen at a time, so older sizes can go.
        Self.waveImages = Self.waveImages.filter { $0.key.side == key.side }
        let image = drawWave(AuroraStyle.waves[index], length: length, area: area, pixel: pixel)
        Self.waveImages[key] = image
        return image
    }

    private func drawWave(_ wave: AuroraStyle.Wave, length: CGFloat, area: CGRect, pixel: CGFloat?) -> CGImage? {
        let side = bounds.width
        let scale = AuroraStyle.waveScale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(area.width * scale), height: Int(area.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let color = wave.color.usingColorSpace(.sRGB), let data = context.data
        else { return nil }

        func height(_ x: CGFloat) -> CGFloat {
            let turn = 2 * CGFloat.pi * x / length
            let y = side * (wave.level + wave.swell * (0.72 * sin(turn) + 0.28 * sin(2 * turn + wave.phase)))
            guard let pixel else { return y }
            return (y / pixel).rounded() * pixel
        }
        let depth = side * AuroraStyle.waveFade
        func strength(_ below: CGFloat) -> CGFloat {
            guard below < depth else { return AuroraStyle.waveFloor }
            return AuroraStyle.waveFloor + (AuroraStyle.waveFill - AuroraStyle.waveFloor) * pow(1 - below / depth, 1.3)
        }
        /// One finished pixel, in the context's premultiplied RGBA order.
        func shade(_ alpha: CGFloat) -> UInt32 {
            func byte(_ value: CGFloat) -> UInt32 { UInt32((value * 255).rounded()) }
            return (byte(color.redComponent * alpha) | byte(color.greenComponent * alpha) << 8 | byte(color.blueComponent * alpha) << 16 | byte(alpha) << 24).littleEndian
        }
        let floor = shade(AuroraStyle.waveFloor)

        // Writes the fade straight into the bitmap. Filling it cell by cell with Core Graphics held up
        // Tuna for about 0.2 seconds each time the tray appeared.
        let pixels = data.bindMemory(to: UInt32.self, capacity: context.bytesPerRow / 4 * context.height)
        let stride = context.bytesPerRow / 4
        let cell = pixel ?? 1 / scale
        let block = Int(cell * scale)
        let surface = CGMutablePath()
        for step in 0..<Int(area.width / cell) {
            let x = area.minX + CGFloat(step) * cell
            let top = height(x)
            if step == 0 { surface.move(to: CGPoint(x: x, y: top)) } else { surface.addLine(to: CGPoint(x: x, y: top)) }
            if pixel != nil { surface.addLine(to: CGPoint(x: x + cell, y: top)) }
            let columns = (step * block)..<min((step + 1) * block, context.width)
            // Rows sit on a fixed grid, so neighbouring columns never overlap or leave gaps.
            var y = (top / cell).rounded() * cell
            while y > area.minY {
                let below = max(0, top - y)
                let value = below < depth ? shade(strength(below)) : floor
                let firstRow = context.height - Int(((y - area.minY) * scale).rounded())
                for row in max(firstRow, 0)..<max(min(firstRow + block, context.height), 0) {
                    for column in columns { pixels[row * stride + column] = value }
                }
                y -= cell
            }
        }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.addPath(surface)
        context.setStrokeColor((wave.color.blended(withFraction: 0.35, of: .white) ?? wave.color).withAlphaComponent(AuroraStyle.waveEdge).cgColor)
        context.setLineWidth(pixel == nil ? 1 : 1.5)
        context.strokePath()
        return context.makeImage()
    }

    private func buildRibbons() {
        let side = bounds.width
        for ribbon in AuroraStyle.ribbons {
            let glow = CAGradientLayer()
            glow.type = .radial
            glow.colors = [1, 0.45, 0].map { ribbon.color.withAlphaComponent(ribbon.alpha * $0).cgColor }
            glow.locations = [0, 0.45, 1]
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            glow.bounds = CGRect(x: 0, y: 0, width: side * ribbon.width, height: side * ribbon.height)
            let from = CGPoint(x: side * ribbon.from.x, y: side * ribbon.from.y)
            glow.position = from
            let drift = CABasicAnimation(keyPath: "position")
            drift.fromValue = from
            drift.toValue = CGPoint(x: side * ribbon.to.x, y: side * ribbon.to.y)
            drift.duration = ribbon.seconds
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glow.add(drift, forKey: "drift")
            content.addSublayer(glow)
        }
    }

    private func buildEdge() {
        let side = bounds.width
        let wheel = CAGradientLayer()
        wheel.type = .conic
        wheel.colors = AuroraStyle.wheel.map(\.cgColor)
        wheel.startPoint = CGPoint(x: 0.5, y: 0.5)
        wheel.endPoint = CGPoint(x: 0.5, y: 0)
        // Large enough to cover the corners while it turns and lags.
        wheel.bounds = CGRect(x: 0, y: 0, width: side * 2.4, height: side * 2.4)
        wheel.position = CGPoint(x: side / 2, y: side / 2)
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = AuroraStyle.turnSeconds
        turn.repeatCount = .infinity
        wheel.add(turn, forKey: "turn")
        content.addSublayer(wheel)

        // Strokes one point apart, each adding just enough opacity to follow a smooth fade inward:
        // a soft glow without a live blur.
        let ring = CALayer()
        ring.frame = bounds
        let outline = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        func opacity(at depth: Int) -> Double {
            depth > AuroraStyle.edgeDepth ? 0 : AuroraStyle.edgePeak * exp(-Double(depth - 1) / AuroraStyle.edgeFade)
        }
        for depth in 1...AuroraStyle.edgeDepth {
            let line = CAShapeLayer()
            line.path = outline
            line.fillColor = nil
            line.strokeColor = NSColor.black.withAlphaComponent(1 - (1 - opacity(at: depth)) / (1 - opacity(at: depth + 1))).cgColor
            line.lineWidth = CGFloat(depth * 2)
            ring.addSublayer(line)
        }
        content.mask = ring
    }
}
