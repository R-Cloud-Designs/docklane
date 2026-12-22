import Foundation

/// How long until a window's thumbnail is taken again: often while its content changes, and
/// twice as long each time it looks the same, so still windows cost next to nothing.
public enum CaptureCadence {
    public static let fastest: TimeInterval = 1
    public static let slowest: TimeInterval = 4

    public static func next(after interval: TimeInterval?, changed: Bool) -> TimeInterval {
        guard let interval, !changed else { return fastest }
        return min(interval * 2, slowest)
    }
}
