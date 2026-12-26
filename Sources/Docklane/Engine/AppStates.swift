import AppKit
import DocklaneCore
import Observation

/// What apps say about themselves without a linked app: a dialog that waits for an answer, and no answer at all.
@MainActor
@Observable
final class AppStates {
    static let shared = AppStates()

    private struct Dialog {
        let element: AXUIElement
        let pid: pid_t
        /// The window it hangs on; its own when it stands alone.
        let window: WindowNumber
        let start = Date()
    }

    /// Dialogs the user has not seen yet.
    private var dialogs: [Dialog] = []
    private var hanging: Set<pid_t> = []
    @ObservationIgnored private var apps = HangingApps()
    @ObservationIgnored private var isAsking = false

    private init() {}

    /// `carriesBadge`: the tile that speaks for the app also shows a dialog without a tile.
    func asks(_ window: DockWindow, carriesBadge: Bool, open: Set<WindowNumber>) -> Bool {
        dialogs.contains { $0.window == window.id || carriesBadge && $0.pid == window.pid && !open.contains($0.window) }
    }

    func hangs(_ pid: pid_t) -> Bool { hanging.contains(pid) }

    /// A window or a sheet of `pid` appeared.
    func appeared(_ element: AXUIElement, pid: pid_t) {
        Task {
            // Its buttons come after it, and what is gone by then asked nothing.
            try? await Task.sleep(for: .seconds(1))
            guard AppSettings.shared.callForAttention, let window = Self.askingWindow(element) else { return }
            dialogs.append(Dialog(element: element, pid: pid, window: window))
            opened(WindowEngine.shared.focusedWindow)
            if dialogs.last?.window == window { callLog.notice("call: asks something") }
        }
    }

    /// Nil when it is no question: only a dialog that holds up its window or app and has a button for Return.
    /// A sheet that shows progress has none.
    private static func askingWindow(_ element: AXUIElement) -> WindowNumber? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard AccessibilityInspector.copyValue(element, kAXDefaultButtonAttribute) != nil else { return nil }
        if AccessibilityInspector.string(element, kAXRoleAttribute) == kAXSheetRole {
            guard let parent = AccessibilityInspector.copyValue(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            return AccessibilityInspector.windowNumber(of: parent as! AXUIElement)
        }
        guard AccessibilityInspector.copyValue(element, kAXModalAttribute) as? Bool == true else { return nil }
        return AccessibilityInspector.windowNumber(of: element)
    }

    /// The user looks at `window`, so they saw its dialog; one without a tile they see with its app.
    func opened(_ window: WindowNumber?) {
        let open = Set(WindowEngine.shared.windows.map(\.id)), front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        end("seen") { $0.window == window || $0.pid == front && !open.contains($0.window) }
    }

    /// Drops dialogs that were answered or whose app quit.
    func refresh() {
        end("gone") { dialog in
            guard !hangs(dialog.pid) else { return false }
            var role: CFTypeRef?
            return AXUIElementCopyAttributeValue(dialog.element, kAXRoleAttribute as CFString, &role) == .invalidUIElement
                || RunningApps.app(for: dialog.pid) == nil
        }
    }

    private func end(_ how: String, _ isOver: (Dialog) -> Bool) {
        guard !dialogs.isEmpty else { return }
        for dialog in dialogs where isOver(dialog) {
            callLog.notice("asks something: \(how, privacy: .public) after \(Int(-dialog.start.timeIntervalSinceNow), privacy: .public) s")
        }
        dialogs.removeAll(where: isOver)
    }

    /// Asks each app one small thing, away from the main thread: one that hangs takes the whole timeout.
    func ask(_ pids: Set<pid_t>) {
        guard !isAsking else { return }
        isAsking = true
        Task {
            let answers = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: pids.map { pid in
                    let app = AXUIElementCreateApplication(pid)
                    AXUIElementSetMessagingTimeout(app, 0.25)
                    var value: CFTypeRef?
                    return (pid, AXUIElementCopyAttributeValue(app, kAXHiddenAttribute as CFString, &value) != .cannotComplete)
                })
            }.value
            isAsking = false
            apps.note(answers, at: Date())
            // The panel is drawn again only when something changed.
            guard apps.hanging != hanging else { return }
            for _ in apps.hanging.subtracting(hanging) { callLog.notice("call: not responding") }
            for _ in hanging.subtracting(apps.hanging) { callLog.notice("not responding: over") }
            hanging = apps.hanging
        }
    }
}
