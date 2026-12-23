import AppKit
import DocklaneCore

/// Keeps windows out of the panel's area while the panel is always visible (like a Dock that
/// doesn't auto-hide). Acts once the mouse button is up and every window stands still, never on
/// full-screen windows, and looks again after every move until the window is clear.
@MainActor
final class WindowClearance {
    /// Where each window was the last time it was clear of the panel.
    private var lastClear: [WindowNumber: CGRect] = [:]
    /// Where a window was before a double click on its title bar made it fill the screen. The next
    /// double click brings it back: macOS can't, as the window no longer has the size it was given.
    private var beforeZoom: [WindowNumber: CGRect] = [:]
    private var lastRoom: [CGDirectDisplayID: (edge: PanelEdge, room: CGRect)] = [:]
    /// Moves that brought a window right back to `frame`: its app insists, so it is left alone.
    private var tries: [WindowNumber: (frame: CGRect, target: CGRect, count: Int, date: Date)] = [:]
    private var pending: Task<Void, Never>?

    /// What the panel leaves free on `screen`, also while it is hidden.
    static func room(on screen: NSScreen) -> CGRect {
        let settings = AppSettings.shared
        return PanelLayout.frames(edge: settings.edge,
                                  thickness: settings.metrics.thickness(for: settings.edge, background: settings.showBackground),
                                  visibleFrame: screen.visibleFrame, autoHide: false).usable
    }

    private var isOn: Bool {
        AppSettings.shared.keepWindowsClear && !AppSettings.shared.autoHide && AccessibilityInspector.isTrusted
    }

    /// Enforces once the button is up and no window moves any more (dragged, or animated by macOS).
    func enforceSoon() {
        guard pending == nil, isOn else { return }
        pending = Task {
            let engine = WindowEngine.shared
            var seen: [CGRect]
            repeat {
                seen = engine.windows.map(\.bounds)
                let pause = tries.isEmpty ? 60 : tries.values.contains { $0.count == 0 } ? 240 : 120
                repeat { try? await Task.sleep(for: .milliseconds(pause)) } while NSEvent.pressedMouseButtons != 0
                engine.refresh()
            } while engine.windows.map(\.bounds) != seen || enforce()
            tries = [:]
            pending = nil
        }
    }

    /// Whether to look again: a window was moved or is about to be.
    private func enforce() -> Bool {
        guard isOn else { return false }
        let edge = AppSettings.shared.edge

        let windows = WindowEngine.shared.windows
        let known = Set(windows.map(\.id))
        lastClear = lastClear.filter { known.contains($0.key) }
        beforeZoom = beforeZoom.filter { known.contains($0.key) }
        // The user doing the same again takes longer than an app that insists.
        tries = tries.filter { $0.value.date.timeIntervalSinceNow > -0.45 }
        var isBusy = false

        for window in windows where window.isOnScreen && !window.isMinimized && window.space == .current {
            let seen = WindowActions.cocoaFrame(of: window)
            guard let screen = NSScreen.screens.max(by: { KeyboardPlacer.overlap($0, seen) < KeyboardPlacer.overlap($1, seen) }),
                  seen != screen.frame else { continue }
            let room = Self.room(on: screen)
            let before = screen.displayID.flatMap { lastRoom[$0] }.flatMap { $0.edge == edge ? $0.room : nil }
            func cleared(_ frame: CGRect) -> CGRect {
                PanelLayout.cleared(frame, room: room, edge: edge, visibleFrame: screen.visibleFrame,
                                    last: lastClear[window.id], lastRoom: before)
            }
            guard cleared(seen) != seen else {
                // Just moved: it may still be on its way.
                guard tries[window.id] == nil else { continue }
                lastClear[window.id] = seen
                if !Self.fills(seen, room) { beforeZoom[window.id] = nil }
                continue
            }
            let frame = WindowActions.liveCocoaFrame(of: window)
            let lastTry = tries[window.id].flatMap { $0.frame == frame ? $0 : nil }, count = lastTry?.count ?? 0
            var target = lastTry?.target ?? cleared(frame)
            guard target != frame, count < 5 else { continue }
            if lastTry == nil, Self.fills(frame, screen.visibleFrame), let last = lastClear[window.id] {
                if !Self.fills(last, room) {
                    beforeZoom[window.id] = last
                } else if let old = beforeZoom[window.id] {
                    target = old
                }
                // macOS holds a window it has just made larger for a moment and undoes every move.
                tries[window.id] = (frame, target, 0, Date())
                isBusy = true
                continue
            }
            lastClear[window.id] = target
            WindowActions.fill(window, frame: target)
            // Larger than asked (the app has a smallest size): off the far side, not under the panel.
            let size = WindowActions.liveCocoaFrame(of: window).size
            if size.width > target.width + 1 || size.height > target.height + 1 {
                WindowActions.move(window, to: CGPoint(x: edge == .right ? target.maxX - size.width : target.minX,
                                                       y: edge == .bottom ? target.minY : target.maxY - size.height),
                                   height: size.height)
            }
            tries[window.id] = (frame, target, count + 1, Date())
            isBusy = true
        }
        for screen in NSScreen.screens {
            if let id = screen.displayID { lastRoom[id] = (edge, Self.room(on: screen)) }
        }
        return isBusy
    }

    /// macOS can leave a small margin around a window that fills the screen.
    private static func fills(_ frame: CGRect, _ area: CGRect) -> Bool {
        abs(frame.minX - area.minX) < 12 && abs(frame.maxX - area.maxX) < 12
            && abs(frame.minY - area.minY) < 12 && abs(frame.maxY - area.maxY) < 12
    }
}
