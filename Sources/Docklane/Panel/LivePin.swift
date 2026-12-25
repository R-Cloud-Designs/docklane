import AppKit
import DocklaneCore

/// Live previews pinned on top of everything: a small always-on-top copy of a window (a video,
/// a build log, a meeting) that follows it live. Drag to move, drag an edge to resize, click to
/// switch to the window, × to unpin. It is away while its window is in use. Scrolling in it scrolls the
/// window when the setting is on.
@MainActor
final class LivePins {
    static let shared = LivePins()

    private var pins: [WindowNumber: LivePinPanel] = [:]
    static let maximum = 4

    private init() {}

    func isPinned(_ window: DockWindow) -> Bool { pins[window.id] != nil }

    func toggle(_ window: DockWindow) {
        if let pin = pins[window.id] {
            pin.close()
            return
        }
        guard pins.count < Self.maximum else { return NSSound.beep() }
        let pin = LivePinPanel(window: window, offset: pins.count) { [weak self] in
            self?.pins[window.id] = nil
        }
        pins[window.id] = pin
        pin.applyVisibility()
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
    private let window: DockWindow
    private let onClose: () -> Void
    private var picture: LivePicture?
    private let closeButton = NSButton()
    private var dragStart: NSPoint?
    private var press: PressGesture?
    private var isClosed = false
    /// Its window is in use, so the copy is not needed. Nil until it was shown or hidden once.
    private var isAway: Bool?
    private let notice = NSTextField(labelWithString: String(localized: "Can't scroll here"))
    private var noticeEnd: Task<Void, Never>?
    private var scrolling: Task<Void, Never>?
    private lazy var scroller = PinScroller { [window] in
        // What a linked app is about to click must not move away under it.
        guard GnomonLink.shared.mark(for: [window], badgeCarriers: [window.id])?.state != .working else { return nil }
        return ScrollBar.of(window, at: $0)
    } refuse: { [weak self] in
        self?.showNotice()
    }

    private static let width: CGFloat = 320
    private static let margin: CGFloat = 16

    init(window: DockWindow, offset: Int, onClose: @escaping () -> Void) {
        self.window = window
        self.onClose = onClose
        let size = Self.size(width: Self.width, for: window.bounds.size)
        let area = NSScreen.main?.visibleFrame ?? .zero
        let origin = CGPoint(x: area.maxX - size.width - Self.margin,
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
        notice.font = .systemFont(ofSize: 11, weight: .medium)
        notice.textColor = .white
        notice.alignment = .center
        notice.wantsLayer = true
        notice.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        notice.layer?.cornerRadius = 7
        notice.alphaValue = 0
        let room = notice.intrinsicContentSize
        notice.frame = CGRect(x: (size.width - room.width - 16) / 2, y: 10, width: room.width + 16, height: room.height)
        notice.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        content.addSubview(notice)
        content.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                               owner: self, userInfo: nil))
        contentView = content
    }

    override func setFrame(_ frame: NSRect, display: Bool) {
        super.setFrame(frame, display: display)
        if !inLiveResize { picture?.resize(to: pixels) }
    }

    /// Nothing is captured for it while it is away.
    func applyVisibility() {
        guard !isClosed else { return }
        let id = window.id
        let isInUse = withObservationTracking {
            let engine = WindowEngine.shared
            // The window in use stays the same on a desktop where it does not show.
            return engine.focusedWindow == id && engine.windows.first { $0.id == id }?.isOnScreen == true
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyVisibility() }
        }
        guard isInUse != isAway else { return }
        isAway = isInUse
        if isInUse { picture?.stop() } else { picture?.start() }
        ignoresMouseEvents = isInUse
        if !isInUse && !isVisible {
            alphaValue = 0
            orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            animator().alphaValue = isInUse ? 0 : 1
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
        press?.dragged(to: now)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; press = nil }
        guard event.clickCount >= 1, press?.isClick(endingAt: NSEvent.mouseLocation) == true else { return }
        if let current = WindowEngine.shared.windows.first(where: { $0.id == window.id }) {
            WindowFocuser.focus(current)
        }
    }

    /// Never brings the window forward: where it cannot scroll, the pin only says so.
    override func scrollWheel(with event: NSEvent) {
        guard AppSettings.shared.scrollInPins, isAway != true,
              let bounds = WindowEngine.shared.windows.first(where: { $0.id == window.id })?.bounds.size else { return }
        let place = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
        let distance = PinScroll.distance(event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas, copy: frame.size, window: bounds)
        let point = PinScroll.point(place, copy: frame.size, window: bounds)
        guard scroller.scroll(distance, at: point, time: event.timestamp), scrolling == nil else { return }
        // The app is asked 30 times a second at most, as often as the copy changes.
        scrolling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(33))
            self?.scrolling = nil
            if self?.isClosed == false { self?.scroller.flush() }
        }
    }

    private func showNotice() {
        notice.animator().alphaValue = 1
        noticeEnd?.cancel()
        noticeEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.notice.animator().alphaValue = 0 }
        }
    }

    @objc private func unpin() { close() }

    override func close() {
        isClosed = true
        picture?.stop()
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
