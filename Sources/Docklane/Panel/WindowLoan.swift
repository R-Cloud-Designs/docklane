import AppKit
import DocklaneCore

/// Hovering a tile borrows its window: the real one comes forward beside the panel, ready to
/// use, and goes back when the pointer leaves it. The keyboard stays with the app in use until
/// the user clicks into the window.
@MainActor
final class WindowLoan {
    static let shared = WindowLoan()

    private struct Loan {
        let window: DockWindow
        let home: CGRect
        var place: CGRect
        /// Where the picture flies from and back to.
        let tile: CGRect
        /// The window in use when the loan began.
        let owner: DockWindow?
        /// Windows that covered this one, back to front.
        let above: [DockWindow]
    }

    private var loan: Loan?
    private var watcher: Timer?
    private var ticksOutside = 0
    private var isBusy = false
    private let capturer = WindowCapturer()
    private let flight = PictureFlight()

    /// Docklane is passing the keyboard back and forth: focus changes are not the user's.
    private(set) var isHandingOver = false
    private var settling: Task<Void, Never>?

    var isOut: Bool { loan != nil }

    private init() {}

    /// Only a window on this desktop can come beside the panel; the others keep the picture.
    static func canLend(_ window: DockWindow) -> Bool {
        AppSettings.shared.hoverOpensWindow && window.isOnScreen && !window.isMinimized && window.space == .current
            && !window.isAppWithoutWindows && !AppSettings.shared.isPrivate(window.bundleID)
    }

    // MARK: - Begin

    func begin(_ window: DockWindow) async {
        let engine = WindowEngine.shared
        // The window before this one may still be on its way back.
        while isBusy { try? await Task.sleep(for: .milliseconds(20)) }
        guard loan?.window.id != window.id, engine.focusedWindow != window.id else { return }
        if loan != nil { await end() }
        let pointer = NSEvent.mouseLocation
        guard loan == nil, !isBusy, PeekController.shared.hovered == window.id,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              let panel = PanelController.shared.panelFrame(on: screen) else { return }
        isBusy = true
        defer { isBusy = false }

        let home = WindowActions.liveCocoaFrame(of: window)
        let edge = AppSettings.shared.edge
        let place = CGRect(origin: PanelLayout.originBeside(panel, size: home.size, pointer: pointer, edge: edge,
                                                            visibleFrame: screen.visibleFrame), size: home.size)
        let metrics = AppSettings.shared.metrics
        let start = metrics.isSmall ? CGSize(width: metrics.iconSize, height: metrics.iconSize)
            : metrics.tileSize(imageSize: home.size, edge: edge)
        let center = edge.isVertical ? CGPoint(x: panel.midX, y: pointer.y) : CGPoint(x: pointer.x, y: panel.midY)
        let tile = CGRect(x: center.x - start.width / 2, y: center.y - start.height / 2, width: start.width, height: start.height)

        let order = WindowCatalog.frontToBack(engine.windows)
        let inFront = order.prefix { $0.id != window.id }.filter { $0.isOnScreen && $0.bounds.intersects(window.bounds) }
        let owner = Self.windowInUse(engine)
        let loan = Loan(window: window, home: home, place: place, tile: tile, owner: owner,
                        above: inFront.filter { $0.id != owner?.id }.reversed())
        self.loan = loan

        let picture = await picture(of: window, size: place.size, scale: screen.backingScaleFactor)
        if let picture { await flight.fly(picture, from: tile, to: place) }

        settling?.cancel()
        isHandingOver = true
        WindowActions.move(window, to: place.origin, height: place.height)
        // Its own task: the hover that asked for this may be cancelled half-way.
        await Task { await WindowFocuser.lift(window, keyboardStaysWith: owner) }.value
        // Some apps limit where their windows go: that is its place then, not the user's doing.
        let actual = WindowActions.liveCocoaFrame(of: window)
        if !Self.same(actual, home) { self.loan?.place = actual }
        flight.land()
        handedOver()
        ticksOutside = 0
        watch()
    }

    /// The window that has the keyboard, or a stand-in for an app in front without one.
    private static func windowInUse(_ engine: WindowEngine) -> DockWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        if let window = engine.windows.first(where: { $0.id == engine.focusedWindow }), window.pid == app.processIdentifier {
            return window
        }
        return DockWindow(id: 0, pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "", appName: "", title: "",
                          bounds: .zero, isOnScreen: false)
    }

    // MARK: - While it is out

    /// Ten looks a second, only while a window is out. Pointer events would not tell about the
    /// app's own menus and pop-ups, which reach outside the window.
    private func watch() {
        watcher?.invalidate()
        watcher = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func look() {
        guard let loan, !isBusy else { return }
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = onScreen.compactMap { entry -> (id: WindowNumber, layer: Int, frame: CGRect)? in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == loan.window.pid,
                  let id = entry[kCGWindowNumber as String] as? WindowNumber, let layer = entry[kCGWindowLayer as String] as? Int,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (id, layer, frame)
        }
        guard let current = mine.first(where: { $0.id == loan.window.id }) else { return forget() }  // closed or minimized

        let height = NSScreen.screens.first?.frame.height ?? 0
        let mouse = NSEvent.mouseLocation
        let pointer = CGPoint(x: mouse.x, y: height - mouse.y)
        let isInside = NSEvent.pressedMouseButtons != 0
            || PeekController.shared.hovered == loan.window.id
            || current.frame.insetBy(dx: -14, dy: -14).contains(pointer)
            || mine.contains { $0.layer > 0 && $0.frame.contains(pointer) }
        ticksOutside = isInside ? 0 : ticksOutside + 1
        if ticksOutside >= 3 { Task { await end() } }
    }

    // MARK: - End

    /// Puts the window back. One the user moved or resized stays: it is theirs now.
    /// `keepInFront`: the user chose it (clicked its tile).
    func end(keepInFront: Bool = false) async {
        guard let loan, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        watcher?.invalidate()

        let window = loan.window
        let wasMoved = !Self.same(WindowActions.liveCocoaFrame(of: window), loan.place)
        // Something else in use than at the start (this window after a click, or another one):
        // that choice stands.
        let focused = WindowEngine.shared.focusedWindow
        let focusUnchanged = focused == loan.owner?.id || (loan.owner?.id == 0 && focused != window.id)
        let goesBehind = !keepInFront && focusUnchanged

        var picture: CGImage?
        if !wasMoved && goesBehind {
            picture = await self.picture(of: window, size: loan.place.size, scale: 2)
            if let picture { flight.show(picture, at: loan.place) }
        }
        settling?.cancel()
        isHandingOver = goesBehind
        if goesBehind, let owner = loan.owner { await WindowFocuser.handBack(to: owner) }
        if !wasMoved { WindowActions.move(window, to: loan.home.origin, height: loan.home.height) }
        // The owner again at the end: another window of its app may have been raised over it.
        let covering = loan.above + [loan.owner].compactMap { $0 }.filter { $0.id != 0 }
        let restacking = Task { if goesBehind { await WindowFocuser.stack(covering, on: window) } }
        if let picture {
            await flight.fly(picture, from: loan.place, to: loan.tile)
            flight.land()
        }
        await restacking.value
        handedOver()
        self.loan = nil
    }

    /// Docklane quits: put the window back at once.
    func endNow() {
        guard let loan else { return }
        if Self.same(WindowActions.liveCocoaFrame(of: loan.window), loan.place) {
            WindowActions.move(loan.window, to: loan.home.origin, height: loan.home.height)
        }
        forget()
    }

    private func forget() {
        watcher?.invalidate()
        loan = nil
    }

    /// Activation notices arrive a moment later; then look at the focus again.
    private func handedOver() {
        settling = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            isHandingOver = false
            WindowEngine.shared.scheduleRefresh()
        }
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    /// nil with Reduce Motion: nothing flies then.
    private func picture(of window: DockWindow, size: CGSize, scale: CGFloat) async -> CGImage? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        return await capturer.capture(window, within: CGSize(width: size.width * scale, height: size.height * scale))?.cgImage
    }
}

/// A picture of the window that grows out of its tile, and shrinks back into it.
@MainActor
private final class PictureFlight {
    private lazy var panel = Self.makePanel()
    private let layer = CALayer()

    /// Returns when the picture has all but arrived.
    func fly(_ picture: CGImage, from start: CGRect, to end: CGRect) async {
        let area = start.union(end).insetBy(dx: -40, dy: -40)
        place(picture, at: start, in: area)
        CATransaction.flush()

        let spring = CASpringAnimation(perceptualDuration: 0.26, bounce: 0.08)
        let target = end.offsetBy(dx: -area.minX, dy: -area.minY)
        let group = CAAnimationGroup()
        let position = spring.copy() as! CASpringAnimation, bounds = spring.copy() as! CASpringAnimation
        position.keyPath = "position"
        position.fromValue = layer.position
        bounds.keyPath = "bounds"
        bounds.fromValue = layer.bounds
        group.animations = [position, bounds]
        group.duration = spring.settlingDuration
        without { layer.frame = target }
        layer.add(group, forKey: "flight")
        try? await Task.sleep(for: .milliseconds(230))
    }

    func show(_ picture: CGImage, at frame: CGRect) { place(picture, at: frame, in: frame.insetBy(dx: -40, dy: -40)) }

    private func place(_ picture: CGImage, at frame: CGRect, in area: CGRect) {
        without {
            layer.removeAllAnimations()
            layer.contents = picture
            layer.frame = frame.offsetBy(dx: -area.minX, dy: -area.minY)
            panel.setFrame(area, display: true)
        }
        if layer.superlayer == nil { panel.contentView?.layer?.addSublayer(layer) }
        layer.masksToBounds = true
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    /// Fades the picture out over what is behind it.
    func land() {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            panel.animator().alphaValue = 0
        } completionHandler: { [panel] in
            MainActor.assumeIsolated { if panel.alphaValue == 0 { panel.orderOut(nil) } }
        }
    }

    private func without(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// Transparent, click-through and left out of window switchers.
    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.setAccessibilitySubrole(.floatingWindow)
        panel.contentView = NSView()
        panel.contentView?.wantsLayer = true
        return panel
    }
}
