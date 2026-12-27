import AppKit
import DocklaneCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PeekModel {
    var window: DockWindow?
    var picture: LivePicture?
    /// Size of the window; its picture has the same shape.
    var size = CGSize.zero
}

/// What hovering a tile opens after a moment: the window itself (see `WindowLoan`), or a large
/// live preview next to the panel for windows that can't come there; click-through.
@MainActor
final class PeekController {
    static let shared = PeekController()

    private let model = PeekModel()
    private var panel: NSPanel?
    private var pending: Task<Void, Never>?
    private var isOpen = false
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
        guard AppSettings.shared.peekEnabled, !GnomonLink.shared.isAskedElsewhere else { return }
        watchContextMenus()
        // The end of a menu is not always reported; no preview would ever open again.
        if menuIsOpen, RunLoop.main.currentMode != .eventTracking { menuIsOpen = false }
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
                self?.show(window)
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
        guard let panel, isOpen else { return }
        isOpen = false
        model.picture?.stop()
        fade(panel, to: 0) { [weak self] in
            // Open again by now: it stays.
            guard let self, !self.isOpen else { return }
            panel.orderOut(nil)
            model.window = nil
            model.picture = nil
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

    private func show(_ window: DockWindow) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        isOpen = true
        model.picture?.stop()
        let picture = LivePicture(of: window, pixels: previewPixelSize(for: window.bounds.size), framesPerSecond: 60,
                                  cornerRadius: 10, blurRadius: 24) { [weak self] size in
            guard let self, self.model.window?.id == window.id else { return }
            self.model.size = size
            self.model.picture?.resize(to: self.previewPixelSize(for: size))
            self.position(panel, imageSize: size)
        }
        model.window = window
        model.size = window.bounds.size
        model.picture = picture
        picture.start()
        // Sized from the window (points), so a small window isn't blown up to its pixel size.
        position(panel, imageSize: window.bounds.size)
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        fade(panel, to: 1)
    }

    /// Pixel size of the preview image on the pointer's display.
    private func previewPixelSize(for windowSize: CGSize) -> CGSize {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let scale = screen?.backingScaleFactor ?? 2
        let fitted = WindowCapturer.fittedSize(for: windowSize, within: Self.maxImageSize(in: area))
        return CGSize(width: fitted.width * scale, height: fitted.height * scale)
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
                    if let picture = model.picture {
                        LivePictureView(picture: picture)
                            .id(ObjectIdentifier(picture))
                            .aspectRatio(model.size, contentMode: .fit)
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
