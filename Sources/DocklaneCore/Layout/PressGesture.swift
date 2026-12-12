import CoreGraphics

/// Tells a click from a drag: a press is a click only if the pointer never went far from where
/// it went down. Measuring only the last drag step would turn the end of any drag into a
/// click. Pure, unit tested.
public struct PressGesture {
    public static let slop: CGFloat = 3

    private let start: CGPoint
    private var moved = false

    public init(at start: CGPoint) {
        self.start = start
    }

    public mutating func dragged(to point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) >= Self.slop { moved = true }
    }

    public func isClick(endingAt point: CGPoint) -> Bool {
        !moved && hypot(point.x - start.x, point.y - start.y) < Self.slop
    }
}
