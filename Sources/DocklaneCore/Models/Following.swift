import Foundation

/// A window the user asked Docklane to keep an eye on.
public struct Follow: Equatable, Sendable {
    public let start: Date
    /// Last change before the window came to rest. Nil while it still changes, and until it changed
    /// at all.
    public internal(set) var quietSince: Date?
}

/// The windows the user follows. Pure, unit tested.
///
/// A picture cannot tell that work is done, only that it came to rest. So a follow that went quiet
/// takes it back when the window changes again, and ends once the user opens the quiet window.
public struct Following: Sendable {
    /// No change for this long means the window went quiet. Longer than `Attention.rest`: a build
    /// has silent steps, and the user counts on this one.
    static let rest: TimeInterval = 30
    /// Longer than it takes to see that a window went out of sight or changed (scan and capture).
    static let noticed: TimeInterval = 12
    /// One change is a clock, or a title bar that lost focus.
    static let minimumChanges = 2

    public private(set) var windows: [WindowNumber: Follow] = [:]
    private var activity: [WindowNumber: (changes: Int, last: Date)] = [:]
    private var hidden: Set<WindowNumber> = []

    public init() {}

    public mutating func follow(_ window: WindowNumber, at now: Date) {
        windows[window] = Follow(start: now)
        activity[window] = nil
    }

    public mutating func stop(_ window: WindowNumber) {
        windows[window] = nil
        activity[window] = nil
    }

    /// A new picture of `window` was taken. `inUse`: the user is looking at it.
    public mutating func captured(_ window: WindowNumber, changed: Bool, inUse: Bool, at now: Date) {
        guard windows[window] != nil else { return }
        if inUse {
            activity[window] = nil
        } else if changed {
            let changes = (activity[window]?.changes ?? 0) + 1
            activity[window] = (changes, now)
            if changes >= Self.minimumChanges { windows[window]?.quietSince = nil }
        } else if let seen = activity[window], now.timeIntervalSince(seen.last) >= Self.rest {
            activity[window] = nil
            if seen.changes >= Self.minimumChanges { windows[window]?.quietSince = seen.last }
        }
    }

    /// A window that changed until it went out of sight may only have stopped drawing, see
    /// `Attention.arranged`. One that was still before that did come to rest.
    public mutating func arranged(_ frontToBack: [DockWindow], at now: Date) {
        let outOfSight = Attention.outOfSight(frontToBack)
        for window in outOfSight.subtracting(hidden) {
            if let seen = activity[window], now.timeIntervalSince(seen.last) < Self.noticed { activity[window] = nil }
        }
        hidden = outOfSight
    }

    public mutating func opened(_ window: WindowNumber) {
        if windows[window]?.quietSince != nil { stop(window) } else { activity[window] = nil }
    }
}
