import AppKit
import ApplicationServices
import os

private let focusLog = Logger(subsystem: "io.github.mertdurukan.docklane", category: "focus")

/// Brings one exact window to the front, switching desktop or full-screen space if needed.
///
/// macOS 14+ silently ignores focus requests from apps that are not active (the window
/// server even reports success), so the sequence is:
/// 1. unhide the target app if it is hidden,
/// 2. activate Docklane itself — allowed because the user just clicked its panel,
/// 3. ask the window server to front the exact window and make it key (switches Space).
///    Always attempted: activation is asynchronous, so `NSApp.isActive` is often still
///    false here even though the request will be honoured,
/// 4. raise the window's Accessibility element (found even on other Spaces),
/// 5. fall back to plain app activation when the exact-window path is unavailable,
/// 6. check a moment later that the window really has focus and retry once, unless a newer
///    request has replaced this one,
/// 7. never leave Docklane holding focus.
///
/// A request from the link has no click behind it, so step 2 may be refused: `isInUse` tells
/// whether the window got there.
@MainActor
public enum WindowFocuser {
    private static var requests = FocusRequests()

    /// Returns false when the window's app is gone; the caller should then hand focus back
    /// to whichever app was in front before Docklane.
    @discardableResult
    public static func focus(_ window: DockWindow) -> Bool {
        guard let app = RunningApps.app(for: window.pid), !app.isTerminated else {
            return false
        }
        if app.isHidden { app.unhide() }
        let request = requests.begin()

        NSApp.activate()
        if !frontWindow(window.id, pid: window.pid) {
            app.activate()
        }

        let element = AccessibilityInspector.element(for: window.id, pid: window.pid)
        if let element { raise(element) }

        // After a Space switch the window settles a moment later; confirm the exact window
        // has focus, otherwise try once more, and make sure focus moved on from Docklane.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            // A newer request (the next ⌘Tab, another click) owns focus now.
            guard requests.isCurrent(request), !app.isTerminated else { return }
            let placement = SpaceDirectory.snapshot(for: [window.id])?.placements[window.id]
            let appIsFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
            let decision = FocusFollowUp.decide(appIsFront: appIsFront, hasFocus: hasFocus(window), placement: placement)
            focusLog.notice("follow-up window=\(window.id, privacy: .public) pid=\(window.pid, privacy: .public) front=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1, privacy: .public) focused=\(AccessibilityInspector.focusedWindowNumber().map(String.init) ?? "nil", privacy: .public) placement=\(String(describing: placement), privacy: .public) element=\(element != nil, privacy: .public) decision=\(String(describing: decision), privacy: .public)")
            switch decision {
            case .done:
                break
            case .refocus:
                if app.isHidden { app.unhide() }
                if !frontWindow(window.id, pid: window.pid) { app.activate() }
                if let element { raise(element) }
            case .openApp:
                // `activate()` does nothing for an app that is already active (measured). Opening
                // it, as the Dock does, makes the app bring its window forward, and macOS goes
                // to that window's space.
                guard let url = app.bundleURL else { break }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                let (number, pid) = (window.id, window.pid)
                NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
                    Task { @MainActor in
                        guard requests.isCurrent(request),
                              let element = AccessibilityInspector.element(for: number, pid: pid) else { return }
                        raise(element)
                    }
                }
            }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                app.activate()
            }
        }
        return true
    }

    // MARK: - Lending a window

    /// Shows `window` on top while `owner` keeps the keyboard. The window server only lifts a
    /// window above the active app's when its app becomes active, so that app is active for the
    /// moment it takes (about 30 ms) and then hands over again without moving any window.
    public static func lift(_ window: DockWindow, keyboardStaysWith owner: DockWindow?) async {
        await handBack(to: window)
        if let owner { frontWindow(owner.id, pid: owner.pid, movesWindows: false) }
    }

    /// Puts `window` in front with the keyboard; returns once it is there.
    public static func handBack(to window: DockWindow) async {
        frontWindow(window.id, pid: window.pid)
        guard window.id != 0 else { return }
        raiseOnly(window)
        await wait { $0.first == window.id }
    }

    /// Stacks `windows` (back to front) on top of `bottom`, under the active app. One at a time:
    /// every app raises its window at its own pace.
    public static func stack(_ windows: [DockWindow], on bottom: DockWindow) async {
        var below = bottom.id
        for window in windows {
            raiseOnly(window)
            await wait { order in
                guard let mine = order.firstIndex(of: window.id), let other = order.firstIndex(of: below) else { return true }
                return mine < other
            }
            below = window.id
        }
    }

    private static func raiseOnly(_ window: DockWindow) {
        guard let element = AccessibilityInspector.element(for: window.id, pid: window.pid) else { return }
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    /// Until the normal windows on screen (front to back) are as asked, 150 ms at most.
    private static func wait(until isDone: ([WindowNumber]) -> Bool) async {
        for _ in 0..<30 {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            if isDone(list.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowNumber as String] as? WindowNumber }) { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The window has the focus, on a space that shows (see `FocusFollowUp`).
    public static func isInUse(_ window: DockWindow) -> Bool {
        hasFocus(window) && (SpaceDirectory.snapshot(for: [window.id])?.placements[window.id] ?? .current) == .current
    }

    private static func hasFocus(_ window: DockWindow) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
            && AccessibilityInspector.focusedWindowNumber() == window.id
    }

    /// `_SLPSSetFrontProcessWithOptions` + two synthetic event records that make the window
    /// key. Returns false if the private calls are unavailable or rejected.
    /// `movesWindows: false` makes the app active but leaves every window where it is.
    @discardableResult
    private static func frontWindow(_ number: WindowNumber, pid: pid_t, movesWindows: Bool = true) -> Bool {
        guard let setFront = PrivateSymbols.setFrontProcessWithOptions,
              let postEvent = PrivateSymbols.postEventRecordTo,
              let processForPID = PrivateSymbols.getProcessForPID else { return false }

        var psn = ProcessSerialNumber()
        guard processForPID(pid, &psn) == noErr else { return false }
        let userGenerated: UInt32 = 0x200
        let noWindows: UInt32 = 0x400
        guard setFront(&psn, number, movesWindows ? userGenerated : userGenerated | noWindows) == .success else { return false }

        // An app in front without a window. Or one that only becomes active again: it finds its key
        // window by itself, and Chromium raises a window that is told to be key.
        guard number != 0, movesWindows else { return true }
        var record = [UInt8](repeating: 0, count: 0xF8)
        record[0x04] = 0xF8
        record[0x3A] = 0x10
        withUnsafeBytes(of: number) { bytes in
            for (offset, byte) in bytes.enumerated() { record[0x3C + offset] = byte }
        }
        for offset in 0x20..<0x30 { record[offset] = 0xFF }
        for phase: UInt8 in [0x01, 0x02] {
            record[0x08] = phase
            _ = record.withUnsafeMutableBufferPointer { postEvent(&psn, $0.baseAddress!) }
        }
        return true
    }

    private static func raise(_ element: AXUIElement) {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }
}
