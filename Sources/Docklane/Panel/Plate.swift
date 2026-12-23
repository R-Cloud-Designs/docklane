import AppKit
import SwiftUI

/// The panel's springs. All of them can be interrupted; none run with Reduce Motion.
enum Motion {
    static func quick(_ reduced: Bool) -> Animation? { reduced ? nil : .spring(duration: 0.22, bounce: 0.15) }
    static func settle(_ reduced: Bool) -> Animation? { reduced ? nil : .spring(duration: 0.42, bounce: 0.2) }
}

/// Bounds of the active window's tile.
struct FocusedTile: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The coloured plate behind the active window's tile. There is one for the whole panel: when
/// another window becomes active it stretches over to that tile, its front end ahead of its back.
struct Plate: View {
    static let corner: CGFloat = 13
    static let calling = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.62, blue: 0.04, alpha: 1) : NSColor(srgbRed: 0.88, green: 0.42, blue: 0, alpha: 1)
    })
    /// Ground for text over any wallpaper.
    static let veil = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.09, green: 0.1, blue: 0.13, alpha: 0.76) : NSColor(white: 1, alpha: 0.8)
    })

    static func hovered(onBackground: Bool) -> Color {
        onBackground ? .primary.opacity(0.13) : Color(nsColor: .windowBackgroundColor)
    }

    let frame: CGRect
    let isVertical: Bool
    /// Last target and direction, updated together so both ends start in the same frame.
    @State private var target: CGRect
    @State private var movesForward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(frame: CGRect, isVertical: Bool) {
        self.frame = frame
        self.isVertical = isVertical
        _target = State(initialValue: frame)
    }

    var body: some View {
        let start = isVertical ? target.minY : target.minX
        let end = isVertical ? target.maxY : target.maxX
        let front: Animation? = reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.1)
        let back: Animation? = reduceMotion ? nil : .spring(duration: 0.46, bounce: 0.16)

        // Two paddings, one per end, each with its own spring.
        GeometryReader { panel in
            let length = isVertical ? panel.size.height : panel.size.width
            RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                .fill(Color(nsColor: .selectedContentBackgroundColor))
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                .padding(isVertical ? .bottom : .trailing, length - end)
                .animation(movesForward ? front : back, value: end)
                .padding(isVertical ? .top : .leading, start)
                .animation(movesForward ? back : front, value: start)
                .padding(isVertical ? .leading : .top, isVertical ? target.minX : target.minY)
                .frame(width: isVertical ? target.maxX : nil, height: isVertical ? nil : target.maxY)
        }
        .onChange(of: frame) { _, new in
            movesForward = (isVertical ? new.minY : new.minX) >= start
            target = new
        }
    }
}

/// Edge of a tile that calls for attention: a light runs around it three times, then a thin line
/// stays. With Reduce Motion there is only the line.
struct RunningLight: View {
    @State private var hasRun = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Plate.corner, style: .continuous)
                .strokeBorder(Plate.calling, lineWidth: 2.5)
                .opacity(hasRun || reduceMotion ? 1 : 0)
                .animation(.easeIn(duration: 0.7).delay(2), value: hasRun)
            if !reduceMotion {
                ZStack {
                    ForEach([0.3, 0.2, 0.1], id: \.self) { length in
                        Comet(head: hasRun ? 3 : 0, length: length)
                            .stroke(Plate.calling.opacity(0.45), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    }
                    Comet(head: hasRun ? 3 : 0, length: 0.03)
                        .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                .animation(.timingCurve(0.3, 0.1, 0.5, 1, duration: 3), value: hasRun)
                .shadow(color: Plate.calling, radius: 5)
                .opacity(hasRun ? 0 : 1)
                .animation(.easeOut(duration: 0.5).delay(2.4), value: hasRun)
            }
        }
        .allowsHitTesting(false)
        .onAppear { hasRun = true }
    }
}

/// Edge of a followed tile. It draws itself around the tile once; then a light travels along it
/// while the window changes, and stands still while the window does. With a known `progress` the
/// edge fills clockwise from the top, and the light stays inside that part. The window server runs it.
struct FollowLight: NSViewRepresentable {
    let color: NSColor
    let isMoving: Bool
    var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> RimView { RimView() }
    func updateNSView(_ view: RimView, context: Context) {
        view.color = color
        view.isAnimated = !reduceMotion
        view.isMoving = isMoving
        view.progress = progress
    }

    final class RimView: NSView {
        private let line = CAShapeLayer(), fill = CAShapeLayer(), glow = CALayer(), light = CAGradientLayer(), lightMask = CAShapeLayer()
        /// Wider and fainter strokes under the bright one: a glow without a blur in every frame.
        private let halos = [(width: 6.0, alpha: 0.28), (10, 0.14), (15, 0.07)].map { halo in
            let shape = CAShapeLayer()
            shape.lineWidth = halo.width
            shape.strokeColor = CGColor(gray: 0, alpha: halo.alpha)
            return shape
        }
        var color = NSColor.controlAccentColor { didSet { if color != oldValue { needsDisplay = true } } }
        var isAnimated = true { didSet { if isAnimated != oldValue { animate() } } }
        var isMoving = false { didSet { if isMoving != oldValue { pace() } } }
        var progress: Double? { didSet { if progress != oldValue { showProgress() } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for shape in [line, fill, lightMask] + halos { shape.fillColor = nil }
            line.lineWidth = 2.5
            fill.lineWidth = 3
            fill.lineCap = .round
            fill.strokeEnd = 0
            lightMask.lineWidth = 3
            lightMask.strokeColor = .black
            halos.forEach(lightMask.addSublayer)
            light.type = .conic
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 0.5)
            light.locations = [0, 0.04, 0.45, 1]
            glow.mask = lightMask
            glow.addSublayer(light)
            layer?.addSublayer(line)
            layer?.addSublayer(fill)
            layer?.addSublayer(glow)
        }

        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            line.strokeColor = color.withAlphaComponent(0.4).cgColor
            fill.strokeColor = color.withAlphaComponent(0.85).cgColor
            let clear = color.withAlphaComponent(0).cgColor
            let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            light.colors = [(isDark ? .white : color).cgColor, color.cgColor, clear, clear]
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let inset = line.lineWidth / 2
            let path = Self.edge(of: bounds.insetBy(dx: inset, dy: inset), corner: Plate.corner - inset)
            for shape in [line, fill, lightMask] + halos {
                shape.frame = bounds
                shape.path = path
            }
            glow.frame = bounds
            let side = hypot(bounds.width, bounds.height) + 24
            light.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            light.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }

        /// Clockwise from the middle of the top.
        private static func edge(of rect: CGRect, corner: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            for (tip, next) in [(CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.midY)),
                                    (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY)),
                                    (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.midY)),
                                    (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY))] {
                path.addArc(tangent1End: tip, tangent2End: next, radius: corner)
            }
            path.closeSubpath()
            return path
        }

        private func showProgress() {
            CATransaction.begin()
            CATransaction.setDisableActions(!isAnimated)
            CATransaction.setAnimationDuration(0.8)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
            fill.strokeEnd = progress ?? 0
            for shape in [lightMask] + halos { shape.strokeEnd = progress ?? 1 }
            CATransaction.commit()
        }

        // Animations are dropped when the view leaves its window.
        override func viewDidMoveToWindow() { if window != nil { animate() } }

        private func animate() {
            light.removeAllAnimations()
            line.removeAllAnimations()
            glow.isHidden = !isAnimated
            guard isAnimated else { return }
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.duration = 0.9
            draw.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            line.add(draw, forKey: "draw")
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * Double.pi
            turn.duration = 5
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            turn.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
            light.add(turn, forKey: "turn")
            pace()
        }

        /// Stops the light where it is, or lets it go on from there.
        private func pace() {
            glow.opacity = isMoving ? 1 : 0.35
            guard isMoving == (light.speed == 0) else { return }
            if isMoving {
                let stoppedAt = light.timeOffset
                light.speed = 1
                light.timeOffset = 0
                light.beginTime = 0
                light.beginTime = light.convertTime(CACurrentMediaTime(), from: nil) - stoppedAt
            } else {
                let now = light.convertTime(CACurrentMediaTime(), from: nil)
                light.speed = 0
                light.timeOffset = now
            }
        }
    }
}

/// A piece of the tile's edge that ends at `head`, counted in laps.
private struct Comet: Shape {
    var head: Double
    let length: Double
    var animatableData: Double {
        get { head }
        set { head = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 1.5
        let edge = RoundedRectangle(cornerRadius: Plate.corner - inset, style: .continuous).path(in: rect.insetBy(dx: inset, dy: inset))
        let end = head.truncatingRemainder(dividingBy: 1), start = end - length
        var path = edge.trimmedPath(from: max(start, 0), to: end)
        if start < 0 && head >= 1 { path.addPath(edge.trimmedPath(from: 1 + start, to: 1)) }
        return path
    }
}

/// Sound level bars for an app that plays sound. The window server runs the animation, so it
/// costs the app nothing.
struct SoundBars: NSViewRepresentable {
    let color: NSColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) {
        view.color = color
        view.isAnimated = !reduceMotion
    }

    final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        var color = NSColor.labelColor { didSet { needsDisplay = true } }
        var isAnimated = true { didSet { if isAnimated != oldValue { animate() } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars.forEach { layer?.addSublayer($0) }
            setAccessibilityElement(true)
            setAccessibilityLabel(String(localized: "Playing audio"))
            toolTip = String(localized: "Playing audio")
        }

        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { bars.forEach { $0.backgroundColor = color.cgColor } }

        override func layout() {
            super.layout()
            let heights: [CGFloat] = [0.55, 1, 0.7, 0.85]
            for (index, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: bounds.height * heights[index])
                bar.position = CGPoint(x: 1.5 + CGFloat(index) * 4, y: bounds.midY)
                bar.cornerRadius = 1.25
            }
        }

        // Animations are dropped when the view leaves its window.
        override func viewDidMoveToWindow() { if window != nil { animate() } }

        private func animate() {
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                guard isAnimated else { continue }
                let pulse = CABasicAnimation(keyPath: "transform.scale.y")
                pulse.fromValue = 1
                pulse.toValue = 0.35
                pulse.duration = [0.42, 0.33, 0.5, 0.38][index]
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.isRemovedOnCompletion = false
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
                bar.add(pulse, forKey: "pulse")
            }
        }
    }
}
