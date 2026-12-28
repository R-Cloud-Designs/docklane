import AppKit
import DocklaneCore

/// Live previews pinned on top of everything: a small always-on-top copy of a window (a video,
/// a build log, a meeting) that follows it live. Drag to move, drag an edge to resize, click to
/// switch to the window, × to unpin. It is away while its window is in use, and makes room for a window
/// that a linked app works in.
@MainActor
final class LivePins {
    static let shared = LivePins()

    private(set) var pins: [WindowNumber: LivePinPanel] = [:]
    static let maximum = 4
    private var isWatching = false
    private var nextLook: Task<Void, Never>?
    private static let memoryKey = "pins"

    private init() {
        // A pin on a screen that is gone comes to one that is there.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.makeRoom() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: nil, queue: .main) { [weak self] note in
            let isPin = note.object is LivePinPanel
            MainActor.assumeIsolated { if isPin { self?.save() } }
        }
    }

    func isPinned(_ window: DockWindow) -> Bool { pins[window.id] != nil }

    func toggle(_ window: DockWindow) {
        if let pin = pins[window.id] {
            pin.close()
            return
        }
        guard pins.count < Self.maximum else { return NSSound.beep() }
        add(window)
        makeRoom()
        save()
    }

    private func add(_ window: DockWindow, at frame: CGRect? = nil) {
        let pin = LivePinPanel(window: window, offset: pins.count, frame: frame) { [weak self] in
            self?.pins[window.id] = nil
            self?.save()
        }
        pins[window.id] = pin
        pin.applyVisibility()
    }

    fileprivate func save() {
        let memory = PinMemory(pins.values.compactMap { PinMemory.Pin($0.window, frame: $0.home) })
        if let data = try? JSONEncoder().encode(memory) { UserDefaults.standard.set(data, forKey: Self.memoryKey) }
    }

    /// After a start of Docklane: the pins of before, where they were.
    func restore(among windows: [DockWindow]) {
        guard let data = UserDefaults.standard.data(forKey: Self.memoryKey),
              let memory = try? JSONDecoder().decode(PinMemory.self, from: data) else { return }
        for (window, frame) in memory.found(among: windows).prefix(Self.maximum) where pins[window.id] == nil { add(window, at: frame) }
        makeRoom()
        linkLog.notice("pins that came back: \(self.pins.count, privacy: .public)")
    }

    /// Gnomon must reach what it clicks. Pins go back when the work is done.
    private func makeRoom() {
        guard !pins.isEmpty else { return }
        let work: [CGRect]
        if isWatching {
            work = GnomonLink.shared.workFrames()
        } else {
            isWatching = true
            work = withObservationTracking { GnomonLink.shared.workFrames() } onChange: { [weak self] in
                Task { @MainActor in
                    self?.isWatching = false
                    self?.makeRoom()
                }
            }
        }
        let panels = NSApp.windows.filter { $0 is DockPanel && $0.isVisible }.map(\.frame)
        // The question comes on the screen after its mark, and can move.
        nextLook?.cancel()
        if GnomonLink.shared.isAskedElsewhere {
            nextLook = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { self?.makeRoom() }
            }
        }
        makeRoom(for: work, beside: panels)
    }

    func makeRoom(for work: [CGRect], beside panels: [CGRect]) {
        for (id, pin) in pins { pin.makeRoom(for: work, beside: panels + pins.filter { $0.key != id }.map(\.value.target)) }
    }

    /// Drops pins whose window is gone.
    func windowsChanged(_ windows: [DockWindow]) {
        let live = Set(windows.map(\.id))
        for (id, pin) in pins where !live.contains(id) { pin.close() }
    }
}

/// The floating panel of one pin.
@MainActor
final class LivePinPanel: NSPanel {
    fileprivate let window: DockWindow
    private let onClose: () -> Void
    private var picture: LivePicture?
    private let closeButton = NSButton()
    private var dragStart: NSPoint?
    private var press: PressGesture?
    private var isClosed = false
    /// Its window is in use, so the copy is not needed.
    private var isInUse = false
    /// It lies over a window that must stay free, and there is no other place.
    private var isInTheWay = false
    /// The screen is locked or off: nobody looks. macOS may end the recording then and not say so.
    private var isUnseen = false
    /// Its window is recorded for it.
    private(set) var isLive = false {
        didSet {
            guard isLive != oldValue else { return }
            if isLive { picture?.start() } else { picture?.stop() }
        }
    }
    /// Nil until it was shown or hidden once.
    private var isAway: Bool?
    private var room = PinRoom()

    private static let width: CGFloat = 320
    private static let margin: CGFloat = 16

    /// `frame`: where it was before; its height follows the window.
    init(window: DockWindow, offset: Int, frame: CGRect? = nil, onClose: @escaping () -> Void) {
        self.window = window
        self.onClose = onClose
        let size = Self.size(width: max(frame?.width ?? Self.width, 160), for: window.bounds.size)
        let area = NSScreen.main?.visibleFrame ?? .zero
        let origin = frame?.origin ?? CGPoint(x: area.maxX - size.width - Self.margin,
                             y: area.minY + Self.margin + CGFloat(offset) * (size.height + Self.margin))
        super.init(contentRect: CGRect(origin: origin, size: size),
                   styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .none
        contentAspectRatio = size
        minSize = CGSize(width: 160, height: 90)
        setAccessibilitySubrole(.floatingWindow)
        setAccessibilityLabel(window.displayTitle)

        let content = NSView(frame: CGRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.cornerRadius = 12
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        content.layer?.backgroundColor = NSColor.black.cgColor
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        content.layer?.borderWidth = 0.5
        let picture = LivePicture(of: window, pixels: pixels, framesPerSecond: 30, cornerRadius: 12, blurRadius: 14) { [weak self] in
            self?.fit($0)
        }
        picture.frame = content.bounds
        picture.autoresizingMask = [.width, .height]
        content.addSubview(picture)
        self.picture = picture

        closeButton.bezelStyle = .circular
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: String(localized: "Unpin Live Preview"))
        closeButton.contentTintColor = .white
        closeButton.frame = CGRect(x: 8, y: size.height - 30, width: 22, height: 22)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        closeButton.target = self
        closeButton.action = #selector(unpin)
        closeButton.isHidden = true
        content.addSubview(closeButton)
        content.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                               owner: self, userInfo: nil))
        contentView = content
    }

    override func setFrame(_ frame: NSRect, display: Bool) {
        super.setFrame(frame, display: display)
        if !inLiveResize { picture?.resize(to: pixels) }
    }

    /// Where it stands once it has arrived.
    var target: CGRect { room.target(of: frame) }

    /// Where the user has it, also while it makes room.
    var home: CGRect { CGRect(origin: room.home ?? target.origin, size: frame.size) }

    func makeRoom(for work: [CGRect], beside others: [CGRect]) {
        guard !isClosed, dragStart == nil else { return }
        let before = (room.home != nil, isInTheWay)
        let origin = room.origin(for: frame, avoiding: work, beside: others, in: (screen ?? NSScreen.main)?.visibleFrame ?? .zero)
        if let origin { move(to: origin) }
        isInTheWay = origin == nil
        if before != (room.home != nil, isInTheWay) {
            linkLog.notice("a pin \(self.isInTheWay ? "went away, no free place" : self.room.home != nil ? "made room" : "is back", privacy: .public)")
        }
        show()
    }

    private func move(to origin: CGPoint) {
        guard origin != frame.origin else { return room.arrived(at: origin) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22
            // The animator is a stand-in, no LivePinPanel: a direct call of the override above crashes.
            (self as NSWindow).animator().setFrame(CGRect(origin: origin, size: frame.size), display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.room.arrived(at: origin) }
        }
    }

    func applyVisibility() {
        guard !isClosed else { return }
        let id = window.id
        (isUnseen, isInUse) = withObservationTracking {
            let engine = WindowEngine.shared
            // The window in use stays the same on a desktop where it does not show.
            return (engine.isPaused, engine.focusedWindow == id && engine.windows.first { $0.id == id }?.isOnScreen == true)
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyVisibility() }
        }
        show()
    }

    /// Nothing is captured for it while it is away.
    private func show() {
        let goes = isInUse || isInTheWay
        isLive = !goes && !isUnseen
        guard goes != isAway else { return }
        isAway = goes
        ignoresMouseEvents = goes
        if !goes && !isVisible {
            alphaValue = 0
            orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            animator().alphaValue = goes ? 0 : 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, self.isAway == true { self.orderOut(nil) } }
        }
    }

    override var canBecomeKey: Bool { false }

    override func mouseEntered(with event: NSEvent) { closeButton.isHidden = false }
    override func mouseExited(with event: NSEvent) { closeButton.isHidden = true }

    // A click switches to the window; a drag moves the pin.
    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        press = PressGesture(at: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let now = NSEvent.mouseLocation
        setFrameOrigin(CGPoint(x: frame.minX + now.x - start.x, y: frame.minY + now.y - start.y))
        dragStart = now
        room = PinRoom()
        press?.dragged(to: now)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; press = nil }
        guard event.clickCount >= 1, press?.isClick(endingAt: NSEvent.mouseLocation) == true else { return LivePins.shared.save() }
        if let current = WindowEngine.shared.windows.first(where: { $0.id == window.id }) {
            WindowFocuser.focus(current)
        }
    }

    @objc private func unpin() { close() }

    override func close() {
        isClosed = true
        isLive = false
        super.close()
        onClose()
    }

    // MARK: - Shape

    private static func size(width: CGFloat, for window: CGSize) -> CGSize {
        let aspect = max(window.height, 1) / max(window.width, 1)
        return CGSize(width: width, height: (width * min(max(aspect, 0.3), 1.6)).rounded())
    }

    /// The window got another shape: so does its copy.
    private func fit(_ window: CGSize) {
        let size = Self.size(width: frame.width, for: window)
        contentAspectRatio = size
        setFrame(CGRect(origin: frame.origin, size: size), display: true)
        picture?.resize(to: pixels)
    }

    private var pixels: CGSize {
        let scale = screen?.backingScaleFactor ?? 2
        return CGSize(width: frame.width * scale, height: frame.height * scale)
    }
}
