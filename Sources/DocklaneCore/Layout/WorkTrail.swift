import Foundation

/// Remembers which windows the user worked in, and notices when they come back after a break.
/// Kept in memory only. Pure, unit tested.
public struct WorkTrail: Sendable {
    public struct Visit: Equatable, Sendable {
        public let window: WindowNumber
        public let last: Date
    }

    /// Shorter than this is no break.
    static let minimumBreak: TimeInterval = 10 * 60
    /// Passing through a window is no work.
    static let minimumStay: TimeInterval = 20
    /// Longer without a hand on the mouse or keyboard is no work any more.
    static let stillThere: TimeInterval = 60

    /// Last used first.
    private var visits: [Visit] = []
    private var current: (window: WindowNumber, since: Date)?
    private var lastInput: Date?

    public init() {}

    /// Called every few seconds. `idle`: seconds since the last input. `isAway`: locked or asleep.
    /// Returns the last windows, once, when the user is back from a break.
    public mutating func tick(window: WindowNumber?, idle: TimeInterval, isAway: Bool, at now: Date) -> [Visit]? {
        guard !isAway else { return nil }
        let input = now.addingTimeInterval(-idle), previous = lastInput ?? input
        lastInput = max(input, previous)
        if input.timeIntervalSince(previous) >= Self.minimumBreak {
            current = nil
            return visits.isEmpty ? nil : visits
        }
        guard let window, idle < Self.stillThere else { return nil }
        if current?.window != window { current = (window, now) }
        if let current, now.timeIntervalSince(current.since) >= Self.minimumStay {
            visits.removeAll { $0.window == window }
            visits.insert(Visit(window: window, last: now), at: 0)
            if visits.count > 20 { visits.removeLast() }
        }
        return nil
    }
}
