import Foundation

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
