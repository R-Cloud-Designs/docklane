import Foundation

/// Which tiles call for the user. Pure, unit tested.
///
/// An app calls when its unread count goes up; a window calls when it kept changing for a while
/// and then came to rest (a build that finished, an assistant that waits for an answer).
/// Opening it ends the call.
public struct Attention: Sendable {
    public struct Calls: Equatable, Sendable {
        public var apps: Set<String> = []
        public var windows: Set<WindowNumber> = []
        public init() {}
    }

    /// Shorter activity is not worth a call.
    static let minimumActivity: TimeInterval = 15
    /// No change for this long means the window came to rest.
    static let rest: TimeInterval = 8

    public private(set) var calls = Calls()
    private var activity: [WindowNumber: (start: Date, last: Date)] = [:]
    private var hidden: Set<WindowNumber> = []

    public init() {}

    /// `front`: the app in use, whose news the user already sees.
    public mutating func badgesChanged(from old: [String: String], to new: [String: String], front: String?) {
        calls.apps.formIntersection(new.keys)
        for (app, badge) in new where app != front && Self.isRise(from: old[app], to: badge) { calls.apps.insert(app) }
    }

    /// A badge that is not a number ("•") only counts when it appears.
    private static func isRise(from old: String?, to new: String) -> Bool {
        guard let old else { return true }
        guard let before = Int(old), let after = Int(new) else { return false }
        return after > before
    }

    /// A new picture of `window` was taken. `ignored`: in use, or playing (a video is not work).
    public mutating func captured(_ window: WindowNumber, changed: Bool, ignored: Bool, at now: Date) {
        if ignored {
            activity[window] = nil
        } else if changed {
            activity[window] = (activity[window]?.start ?? now, now)
        } else if let span = activity[window], now.timeIntervalSince(span.last) >= Self.rest {
            activity[window] = nil
            if span.last.timeIntervalSince(span.start) >= Self.minimumActivity { calls.windows.insert(window) }
        }
    }

    /// Chromium apps stop drawing once nothing of their window shows, which looks like coming to
    /// rest. A window that just went out of sight starts over: one that keeps drawing can still call.
    public mutating func arranged(_ frontToBack: [DockWindow]) {
        let now = Self.outOfSight(frontToBack)
        for window in now.subtracting(hidden) { activity[window] = nil }
        hidden = now
    }

    /// Windows that are off screen or fully behind the ones in front of them.
    static func outOfSight(_ frontToBack: [DockWindow]) -> Set<WindowNumber> {
        var result: Set<WindowNumber> = [], inFront: [CGRect] = []
        for window in frontToBack {
            guard window.isOnScreen else {
                result.insert(window.id)
                continue
            }
            let visible = inFront.reduce([window.bounds]) { parts, cover in parts.flatMap { subtract(cover, from: $0) } }
            if visible.isEmpty { result.insert(window.id) }
            inFront.append(window.bounds)
        }
        return result
    }

    /// What is left of `rect` around `cover`: up to four strips.
    private static func subtract(_ cover: CGRect, from rect: CGRect) -> [CGRect] {
        let hole = rect.intersection(cover)
        guard !hole.isEmpty else { return [rect] }
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: hole.minY - rect.minY),
            CGRect(x: rect.minX, y: hole.maxY, width: rect.width, height: rect.maxY - hole.maxY),
            CGRect(x: rect.minX, y: hole.minY, width: hole.minX - rect.minX, height: hole.height),
            CGRect(x: hole.maxX, y: hole.minY, width: rect.maxX - hole.maxX, height: hole.height),
        ].filter { !$0.isEmpty }
    }

    public mutating func opened(_ window: WindowNumber?, app: String?) {
        if let window {
            calls.windows.remove(window)
            activity[window] = nil
        }
        if let app { calls.apps.remove(app) }
    }

    public mutating func closed(_ window: WindowNumber) {
        opened(window, app: nil)
    }
}
