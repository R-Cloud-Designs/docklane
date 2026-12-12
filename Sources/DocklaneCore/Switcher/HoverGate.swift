import CoreGraphics

/// Lets hovering move the switcher's selection only when the pointer itself moved. A panel
/// that opens under a resting pointer, or cards the grid scrolls under it, would otherwise
/// take the selection away from the keyboard, and releasing ⌘ would switch to that card.
/// Pure, unit tested.
public struct HoverGate {
    private var anchor: CGPoint?

    public init() {}

    /// The switcher opened, or the keyboard moved the selection, with the pointer here.
    public mutating func reset(at location: CGPoint) {
        anchor = location
    }

    /// True if a hover with the pointer at `location` may select.
    public mutating func accepts(_ location: CGPoint) -> Bool {
        if let anchor, abs(location.x - anchor.x) < 1, abs(location.y - anchor.y) < 1 { return false }
        anchor = location
        return true
    }
}
