import AppKit
import DocklaneCore
import SwiftUI
import UniformTypeIdentifiers

/// Content of one panel: pinned launchers, window tiles grouped by app, minimized windows.
struct DockView: View {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let isMainScreen: Bool
    let isOnlyScreen: Bool

    private var engine: WindowEngine { .shared }
    private var settings: AppSettings { .shared }
    @State private var dragging: WindowNumber?
    /// Natural length of the tiles along the edge.
    @State private var length: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let metrics = settings.metrics
        let edge = settings.edge
        let windowsHere = engine.panelWindows(screenFrame: screenFrame, isMainScreen: isMainScreen, isOnlyScreen: isOnlyScreen)
        let arrangement = DockOrdering.arrange(windowsHere, pinned: settings.pinnedApps,
                                               manualOrder: engine.memory.manualOrder)
        let launchers = pinnedLaunchers
        let usable = usableFrame
        let isEmpty = arrangement.open.isEmpty && arrangement.minimized.isEmpty && launchers.isEmpty

        Group {
            if isEmpty {
                Color.clear
                    .onAppear { reportLength(0) }
            } else {
                // Always the same scroll view: swapping views when the tiles stop fitting would
                // cut every animation that changes their length.
                ScrollView(edge.isVertical ? .vertical : .horizontal, showsIndicators: false) {
                    measured(tiles(arrangement, launchers, metrics: metrics, edge: edge, usable: usable), edge: edge)
                }
                .scrollBounceBehavior(.basedOnSize, axes: edge.isVertical ? .vertical : .horizontal)
                .scrollClipDisabled()
                .frame(maxWidth: edge.isVertical ? .infinity : length)
            }
        }
        .padding(edge.insets(PanelMetrics.edgeInset,
                             edgeSide: PanelMetrics.edgeSideInset(background: settings.showBackground)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.isVertical ? .top : .center)
        // Fills the panel window, so the margins around the tiles are inside the card.
        .background {
            if settings.showBackground && !isEmpty {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Plate.veil)
                    .background(VisualEffectView(material: .popover))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                    .padding(edge.insets(0, edgeSide: PanelMetrics.edgeGap))
            }
        }
    }

    // MARK: - Content

    /// Reports the tiles' natural length along the edge, so the panel window can shrink to it
    /// and leave the rest of the edge clickable (inside the scroll view it is the full length).
    private func measured(_ content: some View, edge: PanelEdge) -> some View {
        content.onGeometryChange(for: CGFloat.self) { proxy in
            edge.isVertical ? proxy.size.height : proxy.size.width
        } action: { length in
            self.length = length
            reportLength(length)
        }
    }

    private func reportLength(_ length: CGFloat) {
        PanelController.shared.contentLengthChanged(length, on: displayID)
    }

    @ViewBuilder
    private func tiles(_ arrangement: DockOrdering.Arrangement, _ launchers: [PinnedApp],
                       metrics: PanelMetrics, edge: PanelEdge, usable: CGRect) -> some View {
        let stack = edge.isVertical
            ? AnyLayout(VStackLayout(spacing: metrics.spacing))
            : AnyLayout(HStackLayout(spacing: metrics.spacing))
        let carriers = DockOrdering.badgeCarriers(arrangement.open + arrangement.minimized)
        let order = arrangement.open.map(\.id)
        // One list, so minimizing folds the same tile instead of replacing it.
        let windows = arrangement.open + arrangement.minimized

        stack {
            ForEach(launchers) { app in
                PinnedTile(app: app, badge: engine.badges[app.bundleID], metrics: metrics)
            }
            if !launchers.isEmpty && !(arrangement.open.isEmpty && arrangement.minimized.isEmpty) {
                SectionSeparator(edge: edge)
            }

            ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                if index > 0 && index == order.count {
                    SectionSeparator(edge: edge)
                }
                tile(window, badge: carriers.contains(window.id), metrics: metrics, edge: edge, order: order, usable: usable)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .backgroundPreferenceValue(FocusedTile.self) { anchor in
            GeometryReader { panel in
                if let anchor {
                    Plate(frame: panel[anchor], isVertical: edge.isVertical)
                }
            }
        }
        .animation(Motion.settle(reduceMotion), value: windows.map(\.id))
        .animation(Motion.settle(reduceMotion), value: metrics.isSmall)
    }

    private func tile(_ window: DockWindow, badge: Bool, metrics: PanelMetrics, edge: PanelEdge,
                      order: [WindowNumber], usable: CGRect) -> some View {
        WindowTile(
            window: window,
            image: engine.thumbnails[window.id],
            customLabel: engine.label(for: window),
            isFocused: engine.focusedWindow == window.id,
            isKeyboardSelected: PanelController.shared.navigationSelection == window.id,
            isCalling: engine.isCalling(window, carriesBadge: badge),
            badge: badge ? engine.badges[window.bundleID] : nil,
            isPlayingAudio: badge && engine.isPlayingAudio(window),
            isBusy: engine.busyWindows.contains(window.id),
            metrics: metrics,
            edge: edge,
            usableFrame: usable
        )
        .opacity(dragging == window.id ? 0.4 : 1)
        // SwiftUI reports no end for a drag dropped outside the panel or cancelled with Esc:
        // once the pointer moves over a tile with no button down, the drag is over.
        .onContinuousHover { _ in
            if dragging != nil && NSEvent.pressedMouseButtons == 0 { dragging = nil }
        }
        .onDrag {
            dragging = window.id
            return NSItemProvider(object: String(window.id) as NSString)
        }
        .onDrop(of: [.fileURL, .plainText], delegate: TileDropDelegate(
            target: window, order: order, dragging: $dragging
        ))
    }

    // MARK: - Data

    /// Pinned apps without any window get a launcher tile (main display only, unless set).
    private var pinnedLaunchers: [PinnedApp] {
        guard isMainScreen || settings.pinnedOnAllDisplays else { return [] }
        // Only windows the panels can show count: with "current desktop only", an app whose
        // windows are all elsewhere still gets its launcher instead of vanishing.
        let shown = settings.panelCurrentDesktopOnly ? engine.windows.filter { $0.space == .current } : engine.windows
        let withWindows = Set(shown.map(\.bundleID))
        return settings.pinnedApps.filter { !withWindows.contains($0) }.compactMap(PinnedApp.init)
    }

    private var usableFrame: CGRect {
        let screen = NSScreen.screens.first { $0.frame == screenFrame } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? screenFrame
        return PanelLayout.frames(edge: settings.edge, thickness: settings.metrics.thickness(for: settings.edge, background: settings.showBackground),
                                  visibleFrame: visible, autoHide: settings.autoHide).usable
    }
}

/// A faint line after the pinned apps and before the minimized windows.
private struct SectionSeparator: View {
    let edge: PanelEdge

    var body: some View {
        Capsule()
            .fill(.primary.opacity(0.25))
            .frame(maxWidth: edge.isVertical ? .infinity : 1, maxHeight: edge.isVertical ? 1 : .infinity)
            .padding(edge.isVertical ? .horizontal : .vertical, 10)
    }
}

/// Reorders tiles by drag, or opens dropped Finder files with the window's app.
private struct TileDropDelegate: DropDelegate {
    let target: DockWindow
    let order: [WindowNumber]
    @Binding var dragging: WindowNumber?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target.id, !info.hasItemsConforming(to: [.fileURL]) else { return }
        WindowEngine.shared.move(dragging, before: target.id, currentOrder: order)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: info.hasItemsConforming(to: [.fileURL]) ? .copy : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragging = nil }
        // Finder files carry a file URL; a tile being reordered only carries text.
        guard info.hasItemsConforming(to: [.fileURL]),
              let appURL = RunningApps.app(for: target.pid)?.bundleURL else { return dragging != nil }
        FileDrop.load(info.itemProviders(for: [.fileURL])) { urls in
            WindowActions.open(urls, withApplicationAt: appURL)
        }
        return true
    }
}

/// Collects file URLs from drag providers.
enum FileDrop {
    @MainActor
    static func load(_ providers: [NSItemProvider], then handle: @escaping @MainActor ([URL]) -> Void) {
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                if let url = await loadURL(provider) { urls.append(url) }
            }
            handle(urls)
        }
    }

    // Main-actor isolated like the caller, so the (non-Sendable) provider never crosses actors.
    @MainActor
    private static func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }
}

extension PanelEdge {
    /// `value` on every side except the one facing the screen edge, which gets `edgeSide`.
    func insets(_ value: CGFloat, edgeSide: CGFloat) -> EdgeInsets {
        EdgeInsets(top: self == .top ? edgeSide : value,
                   leading: self == .left ? edgeSide : value,
                   bottom: self == .bottom ? edgeSide : value,
                   trailing: self == .right ? edgeSide : value)
    }
}
