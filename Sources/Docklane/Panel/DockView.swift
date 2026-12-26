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
    /// Windows of the tile that is dragged.
    @State private var dragging: [WindowNumber] = []
    @State private var openStacks: Set<String> = []
    @State private var folding: Task<Void, Never>?
    /// Natural length of the tiles along the edge.
    @State private var length: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let metrics = settings.metrics
        let edge = settings.edge
        let windowsHere = engine.panelWindows(screenFrame: screenFrame, isMainScreen: isMainScreen, isOnlyScreen: isOnlyScreen)
        let arrangement = DockOrdering.arrange(windowsHere, pinned: settings.pinnedApps,
                                               manualOrder: engine.memory.manualOrder)
        let callers = isMainScreen ? GnomonLink.shared.callers(without: shownWindows) : []
        let launchers = pinnedLaunchers.filter { app in !callers.contains { $0.bundleID == app.bundleID } }
        let usable = usableFrame
        let isEmpty = arrangement.open.isEmpty && arrangement.minimized.isEmpty && launchers.isEmpty && callers.isEmpty

        Group {
            if isEmpty {
                Color.clear
                    .onAppear { reportLength(0) }
            } else {
                // Always the same scroll view: swapping views when the tiles stop fitting would
                // cut every animation that changes their length.
                ScrollViewReader { scroller in
                    ScrollView(edge.isVertical ? .vertical : .horizontal, showsIndicators: false) {
                        measured(tiles(arrangement, launchers, callers, metrics: metrics, edge: edge, usable: usable), edge: edge)
                            .takesFirstClick()
                    }
                    // A group at the end of a full panel opens past its edge.
                    .onChange(of: openStacks) { old, new in
                        guard let opened = new.subtracting(old).first else { return }
                        withAnimation(Motion.settle(reduceMotion)) { scroller.scrollTo(opened) }
                    }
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
    private func tiles(_ arrangement: DockOrdering.Arrangement, _ launchers: [PinnedApp], _ callers: [DockWindow],
                       metrics: PanelMetrics, edge: PanelEdge, usable: CGRect) -> some View {
        let layout = edge.isVertical
            ? AnyLayout(VStackLayout(spacing: metrics.spacing))
            : AnyLayout(HStackLayout(spacing: metrics.spacing))
        // One list, so minimizing folds the same tile instead of replacing it.
        let stacks = DockOrdering.stacks(arrangement.open + arrangement.minimized, byApp: settings.groupWindows)
        let windows = stacks.flatMap(\.windows)
        let carriers = DockOrdering.badgeCarriers(windows)
        let order = windows.filter { !$0.isMinimized }.map(\.id)
        let firstMinimized = stacks.firstIndex { $0.windows.allSatisfy(\.isMinimized) }
        let open = Set(stacks.filter { isOpen($0) }.map(\.id))

        layout {
            // First, where a full panel still shows them.
            ForEach(callers) { app in
                WindowTile(window: app, image: nil, customLabel: nil, isFocused: false,
                           call: engine.call(of: app, carriesBadge: true), badge: engine.badges[app.bundleID],
                           mark: GnomonLink.shared.mark(for: [app], badgeCarriers: [app.id]),
                           metrics: metrics, edge: edge, usableFrame: usable)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
            ForEach(launchers) { app in
                PinnedTile(app: app, badge: engine.badges[app.bundleID], metrics: metrics)
            }
            if !launchers.isEmpty && !stacks.isEmpty {
                SectionSeparator(edge: edge)
            }

            ForEach(Array(stacks.enumerated()), id: \.element.id) { index, stack in
                if index > 0 && index == firstMinimized {
                    SectionSeparator(edge: edge)
                }
                Group {
                    if stack.windows.count == 1 {
                        tile(stack.windows[0], carriers: carriers, metrics: metrics, edge: edge, order: order, usable: usable)
                    } else {
                        layout {
                            groupTile(stack, isOpen: open.contains(stack.id), carriers: carriers, metrics: metrics, edge: edge,
                                      order: order, usable: usable)
                            if open.contains(stack.id) {
                                ForEach(stack.windows) { window in
                                    tile(window, carriers: carriers, metrics: metrics, edge: edge, order: order, usable: usable)
                                        .transition(.scale(scale: 0.94, anchor: edge.isVertical ? .top : .leading).combined(with: .opacity))
                                }
                            }
                        }
                        .background {
                            if open.contains(stack.id) {
                                RoundedRectangle(cornerRadius: Plate.corner, style: .continuous)
                                    .fill(settings.showBackground ? AnyShapeStyle(.primary.opacity(0.07)) : AnyShapeStyle(Plate.veil))
                            }
                        }
                    }
                }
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
        .animation(Motion.settle(reduceMotion), value: (callers + windows).map(\.id))
        .animation(Motion.settle(reduceMotion), value: open)
        .animation(Motion.settle(reduceMotion), value: metrics.isSmall)
        .onHover(perform: pointerMoved)
    }

    private func tile(_ window: DockWindow, carriers: Set<WindowNumber>, metrics: PanelMetrics, edge: PanelEdge,
                      order: [WindowNumber], usable: CGRect) -> some View {
        let badge = carriers.contains(window.id)
        return draggable(WindowTile(
            window: window,
            image: engine.tilePicture(of: window.id),
            customLabel: engine.label(for: window),
            isFocused: engine.focusedWindow == window.id,
            isKeyboardSelected: PanelController.shared.navigationSelection == window.id,
            call: engine.call(of: window, carriesBadge: badge),
            badge: badge ? engine.badges[window.bundleID] : nil,
            isPlayingAudio: badge && engine.isPlayingAudio(window),
            isBusy: engine.busyWindows.contains(window.id),
            follow: engine.follows[window.id],
            mark: GnomonLink.shared.mark(for: [window], badgeCarriers: carriers),
            metrics: metrics,
            edge: edge,
            usableFrame: usable
        ), windows: [window], order: order)
    }

    /// Folded, it speaks for all its windows; open, they speak for themselves.
    private func groupTile(_ stack: DockOrdering.Stack, isOpen: Bool, carriers: Set<WindowNumber>, metrics: PanelMetrics,
                           edge: PanelEdge, order: [WindowNumber], usable: CGRect) -> some View {
        let window = engine.lastUsed(of: stack.windows)
        let follows = isOpen ? [] : stack.windows.compactMap { engine.follows[$0.id] }
        let calls = isOpen ? [] : stack.windows.compactMap { engine.call(of: $0, carriesBadge: carriers.contains($0.id)) }
        return draggable(WindowTile(
            window: window,
            image: engine.tilePicture(of: window.id),
            customLabel: engine.label(for: window),
            isFocused: !isOpen && stack.windows.contains { $0.id == engine.focusedWindow },
            call: CallReason.allCases.first(where: calls.contains),
            badge: isOpen ? nil : engine.badges[window.bundleID],
            isPlayingAudio: !isOpen && engine.isPlayingAudio(window),
            isBusy: !isOpen && stack.windows.contains { engine.busyWindows.contains($0.id) },
            follow: follows.first { $0.quietSince != nil } ?? follows.first,
            mark: isOpen ? nil : GnomonLink.shared.mark(for: stack.windows, badgeCarriers: carriers),
            metrics: metrics,
            edge: edge,
            usableFrame: usable,
            group: TileGroup(count: stack.windows.count, isOpen: isOpen) { openStacks.insert(stack.id) }
        ), windows: stack.windows, order: order)
    }

    private func draggable(_ tile: some View, windows: [DockWindow], order: [WindowNumber]) -> some View {
        let ids = windows.map(\.id)
        return tile
            .opacity(dragging == ids ? 0.4 : 1)
            // SwiftUI reports no end for a drag dropped outside the panel or cancelled with Esc:
            // once the pointer moves over a tile with no button down, the drag is over.
            .onContinuousHover { _ in
                if !dragging.isEmpty && NSEvent.pressedMouseButtons == 0 { dragging = [] }
            }
            .onDrag {
                dragging = ids
                return NSItemProvider(object: String(ids[0]) as NSString)
            }
            .onDrop(of: [.fileURL, .plainText], delegate: TileDropDelegate(
                target: windows[0], order: order, dragging: $dragging
            ))
    }

    // MARK: - Groups

    private func isOpen(_ stack: DockOrdering.Stack) -> Bool {
        stack.windows.count > 1 && (openStacks.contains(stack.id)
            || stack.windows.contains { $0.id == PanelController.shared.navigationSelection })
    }

    /// Groups stay open while the pointer is on the panel, so no tile moves away under it, and
    /// while a window that came out of the panel or a menu is in use.
    private func pointerMoved(isInside: Bool) {
        folding?.cancel()
        guard !isInside, !openStacks.isEmpty else { return }
        folding = Task {
            repeat {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            } while WindowLoan.shared.isWarm || PeekController.shared.menuIsOpen || NSEvent.pressedMouseButtons != 0
            openStacks = []
        }
    }

    // MARK: - Data

    /// Only windows the panels can show count: with "current desktop only", an app whose windows
    /// are all elsewhere still gets its launcher instead of vanishing.
    private var shownWindows: [DockWindow] {
        settings.panelCurrentDesktopOnly ? engine.windows.filter { $0.space == .current } : engine.windows
    }

    /// Pinned apps without any window get a launcher tile (main display only, unless set).
    private var pinnedLaunchers: [PinnedApp] {
        guard isMainScreen || settings.pinnedOnAllDisplays else { return [] }
        let withWindows = Set(shownWindows.map(\.bundleID))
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
    @Binding var dragging: [WindowNumber]

    func dropEntered(info: DropInfo) {
        guard let last = dragging.last, !dragging.contains(target.id), !info.hasItemsConforming(to: [.fileURL]) else { return }
        var order = order.filter { !dragging.contains($0) }
        order.insert(contentsOf: dragging, at: order.firstIndex(of: target.id) ?? order.endIndex)
        WindowEngine.shared.move(last, before: target.id, currentOrder: order)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: info.hasItemsConforming(to: [.fileURL]) ? .copy : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragging = [] }
        // Finder files carry a file URL; a tile being reordered only carries text.
        guard info.hasItemsConforming(to: [.fileURL]),
              let appURL = RunningApps.app(for: target.pid)?.bundleURL else { return !dragging.isEmpty }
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
