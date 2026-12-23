import AppKit
import DocklaneCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PeekModel {
    var window: DockWindow?
    var image: NSImage?
}

/// What hovering a tile opens after a moment: the window itself (see `WindowLoan`), or a large
/// live preview next to the panel for windows that can't come there. The preview refreshes every
/// second while open (redrawn only when the window changed); click-through.
@MainActor
final class PeekController {
    static let shared = PeekController()

    private let model = PeekModel()
    private let capturer = WindowCapturer()
    private var panel: NSPanel?
    private var pending: Task<Void, Never>?
    private var refresher: Task<Void, Never>?
    private(set) var hovered: WindowNumber?

    /// True while a tile's context menu is open: the preview would cover it.
    private(set) var menuIsOpen = false
    private var observers: [Any] = []

    private init() {}

    /// A right-click opens a context menu: close the preview and keep it closed until the
    /// menu is gone.
    private func watchContextMenus() {
        guard observers.isEmpty else { return }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown, handler: { [weak self] event in
            MainActor.assumeIsolated {
                self?.hide()
                Task { await WindowLoan.shared.end() }
            }
            return event
        }) {
            observers.append(monitor)
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.menuIsOpen = true
                self?.hide()
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuIsOpen = false }
        })
    }

    func hoverBegan(_ window: DockWindow) {
        guard AppSettings.shared.peekEnabled else { return }
        watchContextMenus()
        guard !menuIsOpen else { return }
        hovered = window.id
        pending?.cancel()
        // Already peeking: move to the new tile at once; otherwise wait for the delay. While a
        // window is out, the pointer may only cross this tile on its way to that window.
        let delay = WindowLoan.shared.isWarm ? 0.15 : panel?.isVisible == true ? 0 : AppSettings.shared.peekDelay
        pending = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, self?.hovered == window.id, self?.menuIsOpen == false else { return }
            if WindowLoan.canLend(window) {
                self?.hidePreview()
                WindowLoan.shared.begin(window)
            } else {
                Task { await WindowLoan.shared.end() }
                await self?.show(window)
            }
        }
    }

    func hoverEnded(_ window: DockWindow) {
        guard hovered == window.id else { return }
        hovered = nil
        pending?.cancel()
        // Small grace period so moving between tiles doesn't flicker.
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, self?.hovered == nil else { return }
            self?.hide()
        }
    }

    /// Whether the preview is open next to the panel on `screen`.
    func isShowing(on screen: NSScreen) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return screen.frame.intersects(panel.frame)
    }

    func hide() {
        pending?.cancel()
        hovered = nil
        hidePreview()
    }

    private func hidePreview() {
        guard let panel, let refresher else { return }
        refresher.cancel()
        self.refresher = nil
        fade(panel, to: 0) { [weak self] in
            // Open again by now: it stays.
            guard let self, self.refresher == nil else { return }
            panel.orderOut(nil)
            model.window = nil
            model.image = nil
        }
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat, then: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = alpha > 0 ? 0.18 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated(then)
        }
    }

    private func show(_ window: DockWindow) async {
        model.window = window
        model.image = WindowEngine.shared.thumbnails[window.id]
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Sized from the window (points), so a small window isn't blown up to its pixel size.
        position(panel, imageSize: window.bounds.size)
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        fade(panel, to: 1)

        // Captured only as large as the preview shows it, and redrawn only when the window's
        // content changed: a still window costs one small capture a second, nothing else.
        let (pixels, scale) = previewPixelSize(for: window.bounds.size)
        refresher?.cancel()
        refresher = Task { [weak self, capturer] in
            var lastFingerprint: UInt64?
            while !Task.isCancelled {
                if let image = await capturer.capture(window, within: pixels) {
                    guard !Task.isCancelled, let self, self.model.window?.id == window.id else { return }
                    if image.fingerprint != lastFingerprint || self.model.image?.size != image.size {
                        lastFingerprint = image.fingerprint
                        let resized = self.model.image.map { !Self.sameAspect($0.size, image.size) } ?? true
                        self.model.image = NSImage(cgImage: image.cgImage, size: image.size)
                        if resized {
                            self.position(panel, imageSize: CGSize(width: image.size.width / scale,
                                                                   height: image.size.height / scale))
                        }
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func sameAspect(_ a: CGSize, _ b: CGSize) -> Bool {
        guard a.height > 0, b.height > 0 else { return false }
        return abs(a.width / a.height - b.width / b.height) < 0.01
    }

    /// Pixel size of the preview image on the pointer's display, and that display's scale.
    private func previewPixelSize(for windowSize: CGSize) -> (CGSize, CGFloat) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let scale = screen?.backingScaleFactor ?? 2
        let fitted = WindowCapturer.fittedSize(for: windowSize, within: Self.maxImageSize(in: area))
        return (CGSize(width: fitted.width * scale, height: fitted.height * scale), scale)
    }

    private static func maxImageSize(in area: CGRect) -> CGSize {
        CGSize(width: area.width * 0.45, height: area.height * 0.6)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.setAccessibilitySubrole(.floatingWindow)
        panel.contentView = NSHostingView(rootView: PeekView(model: model).environment(\.layoutDirection, .leftToRight))
        return panel
    }

    /// Next to the panel on the pointer's display, centred on the pointer along the edge.
    private func position(_ panel: NSPanel, imageSize: CGSize?) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let edge = AppSettings.shared.edge
        let dock = PanelController.shared.panelFrame(on: screen) ?? area

        let image = WindowCapturer.fittedSize(for: imageSize ?? CGSize(width: 16, height: 10), within: Self.maxImageSize(in: area))
        let header: CGFloat = 40
        let size = CGSize(width: max(image.width, 320) + 24, height: image.height + header + 24)
        let gap: CGFloat = 10

        var origin: CGPoint
        switch edge {
        case .left: origin = CGPoint(x: dock.maxX + gap, y: mouse.y - size.height / 2)
        case .right: origin = CGPoint(x: dock.minX - gap - size.width, y: mouse.y - size.height / 2)
        case .bottom: origin = CGPoint(x: mouse.x - size.width / 2, y: dock.maxY + gap)
        case .top: origin = CGPoint(x: mouse.x - size.width / 2, y: dock.minY - gap - size.height)
        }
        origin.x = min(max(origin.x, area.minX + 8), area.maxX - size.width - 8)
        origin.y = min(max(origin.y, area.minY + 8), area.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

private struct PeekView: View {
    let model: PeekModel

    var body: some View {
        if let window = model.window {
            let isPrivate = AppSettings.shared.isPrivate(window.bundleID)
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    if let icon = AppIcons.icon(for: window.pid) {
                        Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                    }
                    Text(verbatim: WindowEngine.shared.label(for: window) ?? window.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let chip = SpaceChip.label(for: window.space) {
                        Label(chip.text, systemImage: chip.symbol).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(height: 20)

                ZStack {
                    if let image = model.image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .blurred(24, if: isPrivate)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if isPrivate {
                        Image(systemName: "lock.fill").font(.system(size: 34)).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(12)
            .background(Plate.veil)
            .background(VisualEffectView(material: .popover))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
        }
    }
}
