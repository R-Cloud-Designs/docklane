import AppKit
import DocklaneCore
import SwiftUI

/// After a break: the last windows the user worked in, beside the panel for a moment. A click goes to one.
@MainActor
final class ReturnCard {
    static let shared = ReturnCard()

    private static let time: Duration = .seconds(12)
    private(set) var panel: NSPanel?
    private var leaving: Task<Void, Never>?

    private init() {}

    /// Not over a film, a call or a presentation: sitting still there was no break. Nor over a question.
    func welcomeBack(_ visits: [WorkTrail.Visit]) {
        let engine = WindowEngine.shared
        guard AppSettings.shared.showReturnCard, AudioActivity.playingBundleIDs().isEmpty, !AudioActivity.isInCall(),
              !GnomonLink.shared.isAskedElsewhere,
              !engine.spaces.contains(where: { $0.isShown && $0.isFullScreen }),
              let screen = NSScreen.main else { return }
        let isPrivate = GnomonLink.shared.learnPrivacy().isPrivate
        let rows = visits.compactMap { visit in
            engine.windows.first { $0.id == visit.window }.map {
                ReturnView.Row(window: $0, last: visit.last,
                               hidesTitle: isPrivate[$0.id] == true || AppSettings.shared.isPrivate($0.bundleID))
            }
        }.prefix(3)
        guard !rows.isEmpty else { return }
        linkLog.notice("the card after a break shows")
        show(Array(rows), on: screen)
    }

    func show(_ rows: [ReturnView.Row], on screen: NSScreen) {
        panel?.orderOut(nil)
        let view = NSHostingView(rootView: ReturnView(rows: rows) { [weak self] window in
            WindowFocuser.focus(window)
            self?.hide()
        } onHover: { [weak self] isInside in
            if isInside { self?.leaving?.cancel() } else { self?.leaveSoon() }
        })
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.setAccessibilitySubrole(.floatingWindow)
        panel.contentView = view
        panel.setFrameOrigin(place(for: panel.frame.size, on: screen))
        self.panel = panel
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        fade(panel, to: 1)
        leaveSoon()
    }

    private func leaveSoon() {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.time)
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        leaving?.cancel()
        guard let panel else { return }
        self.panel = nil
        fade(panel, to: 0) { panel.orderOut(nil) }
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat, then: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = alpha > 0 ? 0.24 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated(then)
        }
    }

    /// Beside the middle of the panel.
    private func place(for size: CGSize, on screen: NSScreen) -> CGPoint {
        let area = screen.visibleFrame, gap: CGFloat = 12
        let dock = PanelController.shared.panelFrame(on: screen)
        let middle = CGPoint(x: (dock ?? area).midX - size.width / 2, y: (dock ?? area).midY - size.height / 2)
        switch AppSettings.shared.edge {
        case .left: return CGPoint(x: (dock?.maxX ?? area.minX) + gap, y: middle.y)
        case .right: return CGPoint(x: (dock?.minX ?? area.maxX) - gap - size.width, y: middle.y)
        case .bottom: return CGPoint(x: middle.x, y: (dock?.maxY ?? area.minY) + gap)
        case .top: return CGPoint(x: middle.x, y: (dock?.minY ?? area.maxY) - gap - size.height)
        }
    }
}

struct ReturnView: View {
    struct Row: Identifiable {
        let window: DockWindow
        let last: Date
        /// A private browser window, or a blurred app: the card names only the app.
        var hidesTitle = false
        var id: WindowNumber { window.id }
        @MainActor var name: String { hidesTitle ? window.appName : WindowEngine.shared.label(for: window) ?? window.displayTitle }
    }

    let rows: [Row]
    let open: (DockWindow) -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Where you were")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 8)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 2) {
                ForEach(rows) { row in
                    Button { open(row.window) } label: { label(row) }
                        .buttonStyle(ReturnRowStyle())
                }
            }
        }
        .padding(10)
        .frame(width: 400)
        .background(Plate.veil)
        .background(VisualEffectView(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
        .onHover(perform: onHover)
    }

    private func label(_ row: Row) -> some View {
        let window = row.window
        return HStack(spacing: 9) {
            if let icon = AppIcons.icon(for: window.pid) {
                Image(nsImage: icon).resizable().frame(width: 24, height: 24)
            }
            Text(verbatim: row.name)
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(row.last, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }
}

private struct ReturnRowStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(shape.fill(.primary.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.09 : 0)))
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}
