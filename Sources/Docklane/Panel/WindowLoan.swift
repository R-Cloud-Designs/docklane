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
        /// Some apps limit where their windows go: at first a different place is not the user's doing.
        var isSettling: Bool { Date().timeIntervalSince(arrival) < 0.5 }
        let screen: NSScreen
        /// The window in use when the loan began.
        var owner: DockWindow?
        /// Windows that covered this one, back to front.
        var above: [DockWindow] = []
    }

    private var wanted: DockWindow?
    private var chosen: WindowNumber?
    private var worker: Task<Void, Never>?
    private var loan: Loan?
    private var watcher: Timer?
    private var ticksOutside = 0
    private var endedAt = Date.distantPast
    private let capturer = WindowCapturer()
    private let fader = PictureFader()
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

    func begin(_ window: DockWindow) {
        guard WindowEngine.shared.focusedWindow != window.id else { return }
        wanted = window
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
        Self.put(loan.window, at: loan.home, from: loan.place.size)
    }

    private func work() {
        guard worker == nil else { return }
        worker = Task {
            while wanted?.id != loan?.window.id {
                // The next one fades in while the last one fades out.
                var next: Loan?
                if let wanted { next = await prepare(wanted) }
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

    /// Fades the window's picture in where the window goes; the window itself has not moved yet.
    private func prepare(_ window: DockWindow) async -> Loan? {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else {
            wanted = nil
            return nil
        }
        let home = WindowActions.liveCocoaFrame(of: window)
        let place = PanelLayout.beside(room: WindowClearance.room(on: screen), size: home.size, pointer: pointer, edge: AppSettings.shared.edge)
        let next = Loan(window: window, home: home, place: place, screen: screen)
        if let picture = await picture(of: next) { fader.appear(picture, of: window.id, at: place, on: screen) }
        return next
    }

    /// Swaps the picture for the window, unless the user changed their mind on the way.
    private func arrive(_ next: Loan) async {
        let window = next.window
        var lastInside = Date()
        while fader.isAppearing(window.id) {
            if PeekController.shared.hovered == window.id || next.place.insetBy(dx: -14, dy: -14).contains(NSEvent.mouseLocation) {
                lastInside = Date()
            } else if wanted?.id == window.id, Date().timeIntervalSince(lastInside) > 0.12 {
                wanted = nil
            }
            guard wanted?.id == window.id else { return turnBack(next) }
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard wanted?.id == window.id else { return turnBack(next) }

        var next = next
        let onScreen = Self.windowsOnScreen(), engine = WindowEngine.shared
        if let index = onScreen.firstIndex(where: { $0.id == window.id }) {
            next.above = onScreen[..<index].filter { $0.layer == 0 && $0.id != next.owner?.id && $0.frame.intersects(onScreen[index].frame) }
                .compactMap { cover in engine.windows.first { $0.id == cover.id } }.reversed()
        }
        loan = next
        settling?.cancel()
        isHandingOver = true
        Self.put(window, at: next.place, from: next.home.size)
        await WindowFocuser.lift(window, keyboardStaysWith: next.owner)
        loan?.arrival = Date()
        fader.vanish(window.id)
        handedOver()
        ticksOutside = 0
        watch()
        showChanges(in: window)
    }

    /// Lights up what is new, once the picture over the window is gone.
    private func showChanges(in window: DockWindow) {
        let areas = WindowEngine.shared.changedAreas(window)
        guard !areas.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard loan?.window.id == window.id, worker == nil else { return }
            changes.show(areas, over: WindowActions.liveCocoaFrame(of: window))
        }
    }

    private func turnBack(_ next: Loan) {
        fader.vanish(next.window.id)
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
        settling?.cancel()
        isHandingOver = !isInUse
        var owner: DockWindow?

        if !wasMoved, let picture = await picture(of: loan) {
            fader.cover(with: picture, of: window.id, at: loan.place, on: loan.screen)
            // Until it is on the screen: the window may only leave from behind it.
            try? await Task.sleep(for: .milliseconds(34))
        }
        // Another window in use than at the start: the user's choice stands.
        if !isInUse, let old = loan.owner, old.id == 0 || old.id == focused {
            owner = old
            await WindowFocuser.handBack(to: old)
        }
        if !wasMoved {
            self.loan?.place = .null
            Self.put(window, at: loan.home, from: loan.place.size)
        }
        fader.vanish(window.id, in: 0.18)
        if !isInUse {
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

    /// Changes the size only when it must: a window too large for the room is made to fit.
    private static func put(_ window: DockWindow, at frame: CGRect, from size: CGSize) {
        if size == frame.size { WindowActions.move(window, to: frame.origin, height: frame.height) } else { WindowActions.fill(window, frame: frame) }
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    private func picture(of loan: Loan) async -> CGImage? {
        let scale = loan.screen.backingScaleFactor
        return await capturer.capture(loan.window, within: CGSize(width: loan.home.width * scale, height: loan.home.height * scale))?.cgImage
    }
}

/// Pictures that let a window appear and disappear where it is, over everything. Nothing travels:
/// a picture comes up out of the light, first on the panel's side, and fades away as a whole.
@MainActor
private final class PictureFader {
    private lazy var panel = Self.makePanel()
    private var pictures: [WindowNumber: (layer: CALayer, arrival: Date)] = [:]

    /// Until the picture hides everything behind it.
    func isAppearing(_ window: WindowNumber) -> Bool { pictures[window].map { $0.arrival > Date() } ?? false }

    func appear(_ image: CGImage, of window: WindowNumber, at frame: CGRect, on screen: NSScreen) {
        vanish(window)
        let seconds = 0.2
        let layer = add(image, at: frame, on: screen)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            fade(layer, from: 0, to: 1, in: seconds)
        } else if let clip = layer.sublayers?.first {
            clip.mask = Self.light(over: clip.bounds, in: seconds)
        }
        panel.contentView?.layer?.addSublayer(layer)
        pictures[window] = (layer, Date().addingTimeInterval(seconds))
        show()
    }

    /// The picture is there at once, under any that is appearing.
    func cover(with image: CGImage, of window: WindowNumber, at frame: CGRect, on screen: NSScreen) {
        vanish(window)
        let layer = add(image, at: frame, on: screen)
        panel.contentView?.layer?.insertSublayer(layer, at: 0)
        pictures[window] = (layer, Date())
        show()
    }

    func vanish(_ window: WindowNumber, in seconds: Double = 0.1) {
        guard let layer = pictures.removeValue(forKey: window)?.layer else { return }
        fade(layer, from: layer.presentation()?.opacity ?? 1, to: 0, in: seconds)
        Task {
            try? await Task.sleep(for: .seconds(seconds + 0.02))
            layer.removeFromSuperlayer()
            if panel.contentView?.layer?.sublayers?.isEmpty ?? true { panel.orderOut(nil) }
        }
    }

    private func show() {
        panel.orderFrontRegardless()
        CATransaction.flush()
    }

    /// The window's shadow around its picture.
    private func add(_ image: CGImage, at frame: CGRect, on screen: NSScreen) -> CALayer {
        if panel.frame != screen.frame {
            panel.contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            pictures = [:]
            panel.setFrame(screen.frame, display: false)
        }
        let shadow = CALayer(), clip = CALayer()
        shadow.frame = frame.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
        shadow.shadowOpacity = 0.35
        shadow.shadowRadius = 20
        shadow.shadowOffset = CGSize(width: 0, height: -10)
        clip.frame = shadow.bounds
        clip.contents = image
        clip.contentsGravity = .resizeAspectFill
        clip.masksToBounds = true
        clip.cornerRadius = 10
        clip.cornerCurve = .continuous
        shadow.addSublayer(clip)
        return shadow
    }

    /// A mask as soft as the picture is long, that opens from the panel's side.
    private static func light(over bounds: CGRect, in seconds: Double) -> CALayer {
        let mask = CAGradientLayer()
        mask.frame = bounds
        mask.colors = [NSColor.black.cgColor, NSColor.clear.cgColor]
        let (left, right) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        let (bottom, top) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
        (mask.startPoint, mask.endPoint) = switch AppSettings.shared.edge {
        case .left: (left, right)
        case .right: (right, left)
        case .bottom: (bottom, top)
        case .top: (top, bottom)
        }
        mask.locations = [1, 2]
        let open = CABasicAnimation(keyPath: "locations")
        open.fromValue = [-1, 0]
        open.toValue = [1, 2]
        open.duration = seconds
        open.timingFunction = CAMediaTimingFunction(name: .easeOut)
        mask.add(open, forKey: nil)
        return mask
    }

    private func fade(_ layer: CALayer, from: Float, to: Float, in seconds: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.opacity = to
        layer.add(fade, forKey: "opacity")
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
