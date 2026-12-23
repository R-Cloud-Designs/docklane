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
    static let calling = Color(red: 1, green: 0.62, blue: 0.04)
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
