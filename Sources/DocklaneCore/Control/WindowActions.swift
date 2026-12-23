import AppKit
import ApplicationServices

/// Everything the window menu can do to a window or its app.
@MainActor
public enum WindowActions {
    /// macOS won't minimize a full-screen window (⌘M does nothing there), so such a window
    /// first leaves full screen, then goes to the Dock once that animation is over.
    public static func minimize(_ window: DockWindow) {
        guard let element = AccessibilityInspector.element(for: window.id, pid: window.pid) else { return }
        guard isFullScreen(element) else {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            return
        }
        let screenSize = size(of: element)
        let fullScreenSpaces = SpaceDirectory.spaces(of: window.id)
        fullScreenMemory.remember(window.id)
        AXUIElementSetAttributeValue(element, fullScreenAttribute, kCFBooleanFalse)
        Task { @MainActor in
            // The attribute flips at once but the animation takes a moment, and a minimize
            // request during it is ignored (checked every 50 ms, up to 3 s). The size can't
            // tell when it ends: Electron apps (Claude) report the new size at once and even
            // answer "minimized" to a request that was ignored. So wait until the window is
            // back on a desktop; without the space calls, until its size stops changing.
            var last = screenSize
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(50))
                if let fullScreenSpaces, let now = SpaceDirectory.spaces(of: window.id) {
                    if FullScreenExit.hasLanded(spaces: now, fullScreenSpaces: fullScreenSpaces,
                                                isListed: isListed(window.id)) { break }
                } else {
                    let current = size(of: element)
                    if current != screenSize && current == last { break }
                    last = current
                }
            }
            for _ in 0..<3 where !AccessibilityInspector.isMinimized(element) {
                AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                try? await Task.sleep(for: .milliseconds(300))
            }
            // Never reached the Dock: a later ordinary restore must not turn full screen on.
            if !AccessibilityInspector.isMinimized(element) { _ = fullScreenMemory.takeRestore(window.id) }
        }
    }

    private static var fullScreenMemory = FullScreenMemory()

    /// A window came back from the Dock (any way: Dock click, Docklane, the app). If it left
    /// full screen only to be minimized, it returns to full screen. The request is ignored
    /// while the restore animation runs, so it is repeated until it holds (up to ~3 s).
    public static func windowRestored(_ element: AXUIElement) {
        guard let number = AccessibilityInspector.windowNumber(of: element),
              fullScreenMemory.takeRestore(number) else { return }
        Task { @MainActor in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(300))
                if isFullScreen(element) { return }
                guard !AccessibilityInspector.isMinimized(element) else { continue }
                AXUIElementSetAttributeValue(element, fullScreenAttribute, kCFBooleanTrue)
            }
        }
    }

    /// The window server knows the window (it drops it from the list mid-transition).
    private static func isListed(_ window: WindowNumber) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]]
        return !(info ?? []).isEmpty
    }

    private static func size(of element: AXUIElement) -> CGSize? {
        guard let value = AccessibilityInspector.copyValue(element, kAXSizeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        AXValueGetValue(value as! AXValue, .cgSize, &size)
        return size
    }

    private static let fullScreenAttribute = "AXFullScreen" as CFString

    private static func isFullScreen(_ element: AXUIElement) -> Bool {
        (AccessibilityInspector.copyValue(element, "AXFullScreen") as? Bool) == true
    }

    /// Presses the window's close button, so the app can still ask to save.
    public static func close(_ window: DockWindow) {
        guard let element = AccessibilityInspector.element(for: window.id, pid: window.pid),
              let button = AccessibilityInspector.copyValue(element, kAXCloseButtonAttribute),
              CFGetTypeID(button) == AXUIElementGetTypeID() else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    /// Moves and resizes the window to `frame` (Cocoa coordinates), optionally restoring it
    /// from the Dock first.
    public static func fill(_ window: DockWindow, frame: CGRect, restoreIfMinimized: Bool = false) {
        guard let element = AccessibilityInspector.element(for: window.id, pid: window.pid) else { return }
        if restoreIfMinimized && AccessibilityInspector.isMinimized(element) {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        // Accessibility positions are top-left based, measured from the main display's top.
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var origin = CGPoint(x: frame.minX, y: mainHeight - frame.maxY)
        var size = frame.size
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        }
    }

    /// Moves the window to `origin` (Cocoa coordinates, bottom-left) at its own size.
    public static func move(_ window: DockWindow, to origin: CGPoint, height: CGFloat) {
        guard let element = AccessibilityInspector.element(for: window.id, pid: window.pid) else { return }
        var point = CGPoint(x: origin.x, y: (NSScreen.screens.first?.frame.height ?? 0) - origin.y - height)
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
        }
    }

    /// Slides the window to `frame` (its own size) instead of jumping there.
    public static func glide(_ window: DockWindow, to frame: CGRect, seconds: Double) async {
        func isAt(_ point: CGPoint) -> Bool {
            let now = liveCocoaFrame(of: window).origin
            return abs(now.x - point.x) < 2 && abs(now.y - point.y) < 2
        }
        let start = liveCocoaFrame(of: window).origin, began = Date()
        while true {
            let time = seconds > 0 ? Date().timeIntervalSince(began) / seconds : 1
            guard time < 1 else { break }
            let left = pow(1 - time, 3)
            let step = CGPoint(x: frame.minX + (start.x - frame.minX) * left, y: frame.minY + (start.y - frame.minY) * left)
            move(window, to: step, height: frame.height)
            // Chromium slides its window by itself and loses its way when told every step.
            guard isAt(step) else { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        move(window, to: frame.origin, height: frame.height)
        for look in 1...60 {
            let now = liveCocoaFrame(of: window)
            if isAt(frame.origin), abs(now.width - frame.width) < 1, abs(now.height - frame.height) < 1 { return }
            // Still not right after its own slide: a slide that was cut short can leave a wrong size.
            if look % 20 == 0 { fill(window, frame: frame) }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The window's frame in Cocoa coordinates (WindowServer bounds are top-left based).
    public static func cocoaFrame(of window: DockWindow) -> CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: window.bounds.minX, y: mainHeight - window.bounds.maxY,
                      width: window.bounds.width, height: window.bounds.height)
    }

    /// The window's frame as the app reports it right now (Cocoa coordinates). The catalog's
    /// bounds lag a move by up to a scan, so a second shortcut press soon after the first would
    /// start again from where the window was. Falls back to those bounds.
    public static func liveCocoaFrame(of window: DockWindow) -> CGRect {
        guard let element = AccessibilityInspector.element(for: window.id, pid: window.pid),
              let size = size(of: element),
              let value = AccessibilityInspector.copyValue(element, kAXPositionAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return cocoaFrame(of: window) }
        var origin = CGPoint.zero
        AXValueGetValue(value as! AXValue, .cgPoint, &origin)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: origin.x, y: mainHeight - origin.y - size.height, width: size.width, height: size.height)
    }

    public static func hideApp(pid: pid_t) {
        RunningApps.app(for: pid)?.hide()
    }

    public static func quitApp(pid: pid_t) {
        RunningApps.app(for: pid)?.terminate()
    }

    /// The Dock's "New Window": bring the app forward, then send it ⌘N.
    public static func newWindow(pid: pid_t) {
        guard let app = RunningApps.app(for: pid) else { return }
        NSApp.activate()
        app.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            let keyN: CGKeyCode = 0x2D
            for isDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyN, keyDown: isDown) else { continue }
                event.flags = .maskCommand
                event.postToPid(pid)
            }
        }
    }

    /// Opens files with the app at `appURL`, like dropping them on its Dock icon.
    public static func open(_ files: [URL], withApplicationAt appURL: URL) {
        guard !files.isEmpty else { return }
        NSWorkspace.shared.open(files, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Brings a running app forward the way clicking its Dock icon does: macOS sends it a
    /// "reopen" event, so an app without windows opens one (Xcode's welcome window, Keychain
    /// Access's main window). Used for apps the window switcher lists without windows.
    /// Returns false when the app is gone.
    @discardableResult
    public static func reopen(pid: pid_t) -> Bool {
        guard let app = RunningApps.app(for: pid), !app.isTerminated else { return false }
        if app.isHidden { app.unhide() }
        NSApp.activate()
        guard let url = app.bundleURL else {
            app.activate()
            return true
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return true
    }

    /// Launches (or activates) an app, e.g. a pinned app without windows.
    public static func launch(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSApp.activate()
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
