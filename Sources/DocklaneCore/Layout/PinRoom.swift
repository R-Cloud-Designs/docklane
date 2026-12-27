import CoreGraphics

/// Where a pinned preview goes when it lies over a window that must stay free. Pure, unit tested.
public struct PinRoom {
    static let margin: CGFloat = 16

    /// Where the user has it, while it makes room.
    public private(set) var home: CGPoint?
    /// Where it is going; its frame is somewhere on the way.
    private var goal: CGPoint?

    public init() {}

    /// Where the pin belongs now: its own place when that is free of `work`. Nil when it is in the way
    /// and there is no other place.
    public mutating func origin(for frame: CGRect, avoiding work: [CGRect], beside others: [CGRect], in area: CGRect) -> CGPoint? {
        let now = CGRect(origin: goal ?? frame.origin, size: frame.size)
        let own = CGRect(origin: home ?? now.origin, size: frame.size)
        let isFree = { (place: CGRect) in !work.contains { $0.intersects(place) } }
        if isFree(own) {
            home = nil
            goal = own.origin
        } else if !isFree(now) {
            guard let place = Self.place(for: own, avoiding: work + others, in: area) else { return nil }
            home = own.origin
            goal = place
        }
        return goal ?? now.origin
    }

    public mutating func arrived(at origin: CGPoint) {
        if goal == origin { goal = nil }
    }

    /// The nearest free place along the left and right side of `area` and of what is taken; nil when there is none.
    /// `taken`: what it must not cover.
    public static func place(for pin: CGRect, avoiding taken: [CGRect], in area: CGRect) -> CGPoint? {
        let inside = area.insetBy(dx: margin, dy: margin)
        guard inside.width >= pin.width, inside.height >= pin.height else { return nil }
        let rows = stride(from: inside.minY, through: inside.maxY - pin.height, by: margin)
        let columns = [inside.minX, inside.maxX - pin.width] + taken.flatMap { [$0.minX - margin - pin.width, $0.maxX + margin] }
        return columns.filter { $0 >= inside.minX && $0 + pin.width <= inside.maxX }
            .flatMap { x in rows.map { CGPoint(x: x, y: $0) } }
            .filter { spot in !taken.contains { $0.intersects(CGRect(origin: spot, size: pin.size)) } }
            .min { distance($0, pin.origin) < distance($1, pin.origin) }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}
