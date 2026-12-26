import Foundation

/// Which apps hang: they answered before, and now do not for a while. An app that never answered may just not
/// know Accessibility. (What macOS says itself, `CGSEventIsAppUnresponsive`, stays false for an app in the
/// background.) Pure, unit tested.
public struct HangingApps {
    static let patience: TimeInterval = 10
    static let minimumAsks = 3

    public private(set) var hanging: Set<pid_t> = []
    private var silence: [pid_t: (since: Date, asks: Int)] = [:]
    private var known: Set<pid_t> = []

    public init() {}

    /// `answers`: every app that was asked now, and whether it answered. The others are forgotten.
    public mutating func note(_ answers: [pid_t: Bool], at now: Date) {
        known.formIntersection(answers.keys)
        silence = silence.filter { answers[$0.key] != nil }
        for (pid, answered) in answers {
            if answered {
                known.insert(pid)
                silence[pid] = nil
            } else if known.contains(pid) {
                silence[pid] = (silence[pid]?.since ?? now, (silence[pid]?.asks ?? 0) + 1)
            }
        }
        hanging = Set(silence.filter { $0.value.asks >= Self.minimumAsks && now.timeIntervalSince($0.value.since) >= Self.patience }.keys)
    }
}

/// Apps that did not answer an Accessibility request lately. Each ask to a hung app waits out
/// the full timeout (measured: 0.27 s), and the scan runs inside the ⌘Tab key handler, so a
/// few hung apps asked on every press would stall the switcher. They are left alone for
/// `pause` seconds and keep their last known state meanwhile. Pure, unit tested.
public struct UnresponsiveApps {
    public static let pause: TimeInterval = 10

    private var since: [pid_t: Date] = [:]

    public init() {}

    public mutating func noteUnanswered(_ pid: pid_t, at now: Date) {
        since[pid] = now
    }

    public mutating func noteAnswered(_ pid: pid_t) {
        since[pid] = nil
    }

    /// True while `pid` should not be asked again.
    public func isPaused(_ pid: pid_t, at now: Date) -> Bool {
        guard let date = since[pid] else { return false }
        return now.timeIntervalSince(date) < Self.pause
    }
}
