import AppKit
import SwiftUI

/// Dims a picture except for `areas` (fractions of it), which get a white outline.
struct ChangeSpotlight: View {
    let areas: [CGRect]

    var body: some View {
        Canvas { context, size in
            let holes = areas.map { area in
                let frame = CGRect(x: area.minX * size.width, y: area.minY * size.height,
                                   width: area.width * size.width, height: area.height * size.height)
                    .insetBy(dx: -4, dy: -3)
                    .intersection(CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2))
                return Path(roundedRect: frame, cornerRadius: 4, style: .continuous)
            }
            context.drawLayer { shade in
                shade.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.5)))
                shade.blendMode = .destinationOut
                for hole in holes { shade.fill(hole, with: .color(.black)) }
            }
            for hole in holes { context.stroke(hole, with: .color(.white), lineWidth: 1.5) }
        }
        .allowsHitTesting(false)
    }
}

/// The spotlight over a real window, for a moment. Clicks go through it.
@MainActor
final class ChangeOverlay {
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.setAccessibilitySubrole(.floatingWindow)
        return panel
    }()
    private var showing: Task<Void, Never>?

    func show(_ areas: [CGRect], over frame: CGRect) {
        guard !areas.isEmpty else { return }
        showing?.cancel()
        panel.contentView = NSHostingView(rootView: ChangeSpotlight(areas: areas)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        fade(to: 1, seconds: 0.15)
        showing = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            fade(to: 0, seconds: 0.35)
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    func hide() {
        guard showing != nil else { return }
        showing?.cancel()
        showing = nil
        panel.orderOut(nil)
    }

    private func fade(to alpha: CGFloat, seconds: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            panel.animator().alphaValue = alpha
        }
    }
}
