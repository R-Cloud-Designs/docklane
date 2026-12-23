import AppKit
import DocklaneCore

/// Hovering a tile borrows its window: the real one comes forward beside the panel, ready to
/// use, and goes back when the pointer leaves it. The keyboard stays with the app in use until
/// the user clicks into the window.
///
/// The pointer only says which window it wants (`wanted`). One worker brings the screen there and
/// looks at the latest wish after every step, so a change of mind never waits in a queue.
@MainActor
final class WindowLoan {
    static let shared = WindowLoan()

    private struct Loan {
        let window: DockWindow
        let home: CGRect
        /// Null once the window is on its way home.
        var place: CGRect
        var arrival = Date.distantFuture
        /// Chromium slides to its place, and some apps limit where their windows go: until then a
        /// different place is not the user's doing.
        var isSettling: Bool { Date().timeIntervalSince(arrival) < 0.5 }
        /// Where the picture flies from and back to.
        let tile: CGRect
        let screen: NSScreen
        /// The window in use when the loan began.
        var owner: DockWindow?
        /// Windows that covered this one, back to front.
        var above: [DockWindow] = []
    }

    private var wanted: (window: DockWindow, tile: CGRect?)?
    private var chosen: WindowNumber?
    private var worker: Task<Void, Never>?
    private var loan: Loan?
    private var watcher: Timer?
    private var ticksOutside = 0
    private var endedAt = Date.distantPast
    /// The window that went back last: it may still be sliding.
    private var lastHome: (window: WindowNumber, frame: CGRect)?
    private let capturer = WindowCapturer()
    private let flight = PictureFlight()
    private let changes = ChangeOverlay()

    /// Docklane is passing the keyboard back and forth: focus changes are not the user's.
    private(set) var isHandingOver = false
    private var settling: Task<Void, Never>?

    /// A window is out or was a moment ago: the next one needs no long wait.
    var isWarm: Bool { wanted != nil || worker != nil || Date().timeIntervalSince(endedAt) < 0.5 }

    private init() {}

    /// Only a window on this desktop can come beside the panel; the others keep the picture.
    static func canLend(_ window: DockWindow) -> Bool {
        AppSettings.shared.hoverOpensWindow && window.isOnScreen && !window.isMinimized && window.space == .current
            && !window.isAppWithoutWindows && !AppSettings.shared.isPrivate(window.bundleID)
    }

    /// Where a borrowed window belongs, for everything that remembers or arranges windows.
    func home(of window: WindowNumber) -> CGRect? { loan?.window.id == window ? loan?.home : nil }

    // MARK: - Wishes

    /// `tile`: the tile on the screen (Cocoa coordinates).
    func begin(_ window: DockWindow, from tile: CGRect? = nil) {
        guard WindowEngine.shared.focusedWindow != window.id else { return }
        wanted = (window, tile)
        chosen = nil
        work()
    }

    /// Puts the window back. One the user moved or resized stays: it is theirs now.
    /// `keepInFront`: the window the user chose (clicked its tile).
    func end(keepInFront: WindowNumber? = nil) async {
        wanted = nil
        chosen = keepInFront
        work()
        await worker?.value
    }

    /// Docklane quits: put the window back at once.
    func endNow() {
        watcher?.invalidate()
        guard let loan, loan.place.isNull || loan.isSettling || Self.same(WindowActions.liveCocoaFrame(of: loan.window), loan.place) else { return }
        WindowActions.move(loan.window, to: loan.home.origin, height: loan.home.height)
    }

    private func work() {
        guard worker == nil else { return }
        worker = Task {
            while wanted?.window.id != loan?.window.id {
                // The next one takes off while the last one is still on its way back.
                var next: Loan?
                if let wanted { next = await takeOff(wanted.window, from: wanted.tile) }
                var owner: DockWindow?
                if loan != nil { owner = await giveBack() }
                if var next {
                    next.owner = owner ?? Self.windowInUse()
                    await arrive(next)
                }
            }
            worker = nil
        }
    }

    // MARK: - Out

    /// Sends the picture on its way; the window itself has not moved yet.
    private func takeOff(_ window: DockWindow, from tile: CGRect?) async -> Loan? {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              let panel = PanelController.shared.panelFrame(on: screen) else {
            wanted = nil
            return nil
        }
        var home = WindowActions.liveCocoaFrame(of: window)
        if let lastHome, lastHome.window == window.id, Date().timeIntervalSince(endedAt) < 0.5 { home = lastHome.frame }
        let place = CGRect(origin: PanelLayout.originBeside(panel, size: home.size, pointer: pointer, edge: AppSettings.shared.edge,
                                                            visibleFrame: screen.visibleFrame), size: home.size)
        let start = tile ?? CGRect(x: pointer.x - 40, y: pointer.y - 15, width: 80, height: 30)
        // Reduce Motion: the picture fades in and out where the window goes.
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let next = Loan(window: window, home: home, place: place, tile: calm ? place : start, screen: screen)
        if let picture = await picture(of: next) {
            flight.show(picture, of: window.id, at: next.tile, on: screen, isNext: true)
            flight.fly(window.id, to: place)
        }
        return next
    }

    /// Swaps the picture for the window, unless the user changed their mind on the way.
    private func arrive(_ next: Loan) async {
        let window = next.window
        var lastInside = Date()
        while flight.isInTheAir(window.id) {
            if PeekController.shared.hovered == window.id || next.place.insetBy(dx: -14, dy: -14).contains(NSEvent.mouseLocation) {
                lastInside = Date()
            } else if wanted?.window.id == window.id, Date().timeIntervalSince(lastInside) > 0.12 {
                wanted = nil
            }
            guard wanted?.window.id == window.id else { return turnBack(next) }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard wanted?.window.id == window.id else { return turnBack(next) }

        var next = next
        let onScreen = Self.windowsOnScreen(), engine = WindowEngine.shared
        if let index = onScreen.firstIndex(where: { $0.id == window.id }) {
            next.above = onScreen[..<index].filter { $0.layer == 0 && $0.id != next.owner?.id && $0.frame.intersects(onScreen[index].frame) }
                .compactMap { cover in engine.windows.first { $0.id == cover.id } }.reversed()
        }
        loan = next
        settling?.cancel()
        isHandingOver = true
        WindowActions.move(window, to: next.place.origin, height: next.place.height)
        await WindowFocuser.lift(window, keyboardStaysWith: next.owner)
        loan?.arrival = Date()
        flight.land(window.id)
        handedOver()
        ticksOutside = 0
        watch()
        showChanges(in: window)
    }

    /// Lights up what is new, once the window has come to its place (Chromium slides there).
    private func showChanges(in window: DockWindow) {
        let areas = WindowEngine.shared.changedAreas(window)
        guard !areas.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard loan?.window.id == window.id, worker == nil else { return }
            changes.show(areas, over: WindowActions.liveCocoaFrame(of: window))
        }
    }

    private func turnBack(_ next: Loan) {
        let toWindow = chosen == next.window.id && next.tile != next.place
        flight.fly(next.window.id, to: toWindow ? next.home : next.tile)
        flight.land(next.window.id, after: 0.13)
        endedAt = Date()
    }

    /// The window that has the keyboard, or a stand-in for an app in front without one.
    private static func windowInUse() -> DockWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let engine = WindowEngine.shared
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
        guard let loan, worker == nil else { return }
        let mine = Self.windowsOnScreen().filter { $0.pid == loan.window.pid }
        guard let current = mine.first(where: { $0.id == loan.window.id }) else {  // closed or minimized
            watcher?.invalidate()
            changes.hide()
            self.loan = nil
            wanted = nil
            return
        }
        if loan.isSettling, NSEvent.pressedMouseButtons == 0 { self.loan?.place = WindowActions.liveCocoaFrame(of: loan.window) }
        let mouse = NSEvent.mouseLocation
        let pointer = CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.height ?? 0) - mouse.y)
        let isInside = NSEvent.pressedMouseButtons != 0
            || PeekController.shared.hovered == loan.window.id
            || current.frame.insetBy(dx: -14, dy: -14).contains(pointer)
            || mine.contains { $0.layer > 0 && $0.frame.contains(pointer) }
        ticksOutside = isInside ? 0 : ticksOutside + 1
        if ticksOutside >= 3 { Task { await end() } }
    }

    /// Front to back, in window server coordinates (top-left).
    private static func windowsOnScreen() -> [(id: WindowNumber, pid: pid_t, layer: Int, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber as String] as? WindowNumber, let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = entry[kCGWindowLayer as String] as? Int, let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (id, pid, layer, frame)
        }
    }

    // MARK: - Back

    /// Returns the window that has the keyboard again, for the next loan.
    private func giveBack() async -> DockWindow? {
        guard let loan else { return nil }
        watcher?.invalidate()
        changes.hide()
        let window = loan.window
        let focused = AccessibilityInspector.focusedWindowNumber() ?? WindowEngine.shared.focusedWindow
        let isInUse = chosen == window.id || focused == window.id
        let wasMoved = !loan.isSettling && !Self.same(WindowActions.liveCocoaFrame(of: window), loan.place)
        lastHome = wasMoved ? nil : (window.id, loan.home)
        settling?.cancel()
        isHandingOver = !isInUse
        var owner: DockWindow?

        if isInUse {
            if !wasMoved {
                self.loan?.place = .null
                let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                await WindowActions.glide(window, to: loan.home, seconds: calm ? 0 : 0.22)
            }
        } else {
            let picture = wasMoved ? nil : await picture(of: loan)
            if let picture {
                flight.show(picture, of: window.id, at: loan.place, on: loan.screen, isNext: false)
                // Until it is on the screen: the window may only leave from behind it.
                try? await Task.sleep(for: .milliseconds(34))
            }
            // Another window in use than at the start: the user's choice stands.
            if let old = loan.owner, old.id == 0 || old.id == focused {
                owner = old
                await WindowFocuser.handBack(to: old)
            }
            if !wasMoved {
                self.loan?.place = .null
                WindowActions.move(window, to: loan.home.origin, height: loan.home.height)
            }
            if picture != nil {
                flight.fly(window.id, to: loan.tile)
                flight.land(window.id, after: 0.13)
            }
            // The owner again at the end: another window of its app may have been raised over it.
            let user = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let covering = (loan.above + [loan.owner].compactMap { $0 }).filter { $0.id != 0 && (owner != nil || $0.pid != user) }
            if chosen != window.id { await WindowFocuser.stack(covering, on: window) }
        }
        handedOver()
        if Date().timeIntervalSince(loan.arrival) > 1 { WindowEngine.shared.looked(at: window) }
        endedAt = Date()
        self.loan = nil
        return owner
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

    private func picture(of loan: Loan) async -> CGImage? {
        let scale = loan.screen.backingScaleFactor
        return await capturer.capture(loan.window, within: CGSize(width: loan.home.width * scale, height: loan.home.height * scale))?.cgImage
    }
}

/// Pictures of windows that unroll out of their tiles and roll back into them, over everything.
@MainActor
private final class PictureFlight {
    /// The window's shadow around its picture, which shows as much of its top as fits.
    private final class Picture {
        let shadow = CALayer(), clip = CALayer(), image = CALayer()
        var shape: CGFloat = 1
        var arrival = Date()
        var landing: Task<Void, Never>?
    }

    private lazy var panel = Self.makePanel()
    private var pictures: [WindowNumber: Picture] = [:]

    /// Until the picture has all but arrived.
    func isInTheAir(_ window: WindowNumber) -> Bool { pictures[window].map { $0.arrival > Date() } ?? false }

    /// Puts a picture at `frame`; one that is still in the air stays where it is.
    func show(_ image: CGImage, of window: WindowNumber, at frame: CGRect, on screen: NSScreen, isNext: Bool) {
        if panel.frame != screen.frame {
            pictures.values.forEach { $0.shadow.removeFromSuperlayer() }
            pictures = [:]
            panel.setFrame(screen.frame, display: false)
        }
        let known = pictures[window]
        let picture = known ?? Picture()
        picture.landing?.cancel()
        picture.shape = CGFloat(image.height) / CGFloat(image.width)
        without {
            picture.image.contents = image
            picture.shadow.zPosition = isNext ? 1 : 0
            picture.shadow.removeAnimation(forKey: "fade")
        }
        if known == nil {
            pictures[window] = picture
            without { build(picture) }
            place(picture, at: frame, isAnimated: false)
            if isNext { fade(picture, from: 0, to: 1, duration: 0.08) }
        }
        panel.orderFrontRegardless()
        CATransaction.flush()
    }

    func fly(_ window: WindowNumber, to frame: CGRect) {
        guard let picture = pictures[window] else { return }
        place(picture, at: frame, isAnimated: true)
        picture.arrival = Date().addingTimeInterval(0.23)
    }

    /// Fades the picture out over what is behind it.
    func land(_ window: WindowNumber, after delay: Double = 0) {
        guard let picture = pictures[window] else { return }
        fade(picture, from: 1, to: 0, duration: 0.1, delay: delay)
        picture.landing = Task {
            try? await Task.sleep(for: .seconds(delay + 0.1))
            guard !Task.isCancelled else { return }
            picture.shadow.removeFromSuperlayer()
            pictures[window] = nil
            if pictures.isEmpty { panel.orderOut(nil) }
        }
    }

    private func build(_ picture: Picture) {
        picture.shadow.shadowOpacity = 0.35
        picture.shadow.shadowRadius = 20
        picture.shadow.shadowOffset = CGSize(width: 0, height: -10)
        picture.clip.masksToBounds = true
        picture.clip.cornerRadius = 10
        picture.clip.cornerCurve = .continuous
        picture.clip.addSublayer(picture.image)
        picture.shadow.addSublayer(picture.clip)
        panel.contentView?.layer?.addSublayer(picture.shadow)
    }

    private func place(_ picture: Picture, at frame: CGRect, isAnimated: Bool) {
        let height = frame.width * picture.shape
        move(picture.shadow, to: frame.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY), isAnimated)
        move(picture.clip, to: CGRect(origin: .zero, size: frame.size), isAnimated)
        move(picture.image, to: CGRect(x: 0, y: frame.height - height, width: frame.width, height: height), isAnimated)
    }

    /// Added on top of the motion that is still going on, so a picture that turns round slows
    /// down first instead of jerking.
    private func move(_ layer: CALayer, to frame: CGRect, _ isAnimated: Bool) {
        let position = layer.position, size = layer.bounds.size
        without { layer.frame = frame }
        guard isAnimated else { return }
        let way = CGPoint(x: position.x - layer.position.x, y: position.y - layer.position.y)
        // Width and height apart: Core Animation drops the minus sign of a whole rectangle.
        for (key, from, to) in [("position", NSValue(point: way), NSValue(point: .zero)),
                                ("bounds.size.width", (size.width - layer.bounds.width) as NSNumber, 0 as NSNumber),
                                ("bounds.size.height", (size.height - layer.bounds.height) as NSNumber, 0 as NSNumber)] {
            let spring = CASpringAnimation(perceptualDuration: 0.26, bounce: 0.08)
            spring.keyPath = key
            spring.isAdditive = true
            spring.fromValue = from
            spring.toValue = to
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: nil)
        }
    }

    private func fade(_ picture: Picture, from: Float, to: Float, duration: Double, delay: Double = 0) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.beginTime = CACurrentMediaTime() + delay
        fade.duration = duration
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        picture.shadow.add(fade, forKey: "fade")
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
