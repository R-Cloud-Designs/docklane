import CoreGraphics

/// Where a pinned preview goes when it lies over a window that must stay free. Pure, unit tested.
public enum PinRoom {
    static let margin: CGFloat = 16

    /// The nearest free place along the left and right side of `area`; nil when there is none.
    /// `taken`: what it must not cover.
    public static func place(for pin: CGRect, avoiding taken: [CGRect], in area: CGRect) -> CGPoint? {
        let inside = area.insetBy(dx: margin, dy: margin)
        guard inside.width >= pin.width, inside.height >= pin.height else { return nil }
        let rows = stride(from: inside.minY, through: inside.maxY - pin.height, by: margin)
        return [inside.minX, inside.maxX - pin.width]
            .flatMap { x in rows.map { CGPoint(x: x, y: $0) } }
            .filter { spot in !taken.contains { $0.intersects(CGRect(origin: spot, size: pin.size)) } }
            .min { distance($0, pin.origin) < distance($1, pin.origin) }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}
