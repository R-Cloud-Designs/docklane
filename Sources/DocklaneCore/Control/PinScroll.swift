import Foundation

/// Scrolling in a small copy of a window: from the copy to the window. Pure, unit tested.
public enum PinScroll {
    /// Window points for one line of a mouse wheel.
    static let line: CGFloat = 40

    /// How much smaller the whole window is drawn, centred in a copy of this size.
    static func scale(copy: CGSize, window: CGSize) -> CGFloat? {
        guard copy.width > 0, copy.height > 0, window.width > 0, window.height > 0 else { return nil }
        return min(copy.width / window.width, copy.height / window.height)
    }

    /// The point of the window under `point` of the copy, both counted from the top left. Nil beside
    /// the picture.
    public static func point(_ point: CGPoint, copy: CGSize, window: CGSize) -> CGPoint? {
        guard let scale = scale(copy: copy, window: window) else { return nil }
        let x = (point.x - (copy.width - window.width * scale) / 2) / scale
        let y = (point.y - (copy.height - window.height * scale) / 2) / scale
        guard (0..<window.width).contains(x), (0..<window.height).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// How far the window scrolls for one event. On a trackpad the copy stays under the fingers.
    public static func distance(_ delta: CGFloat, isPrecise: Bool, copy: CGSize, window: CGSize) -> CGFloat {
        guard isPrecise else { return delta * line }
        return scale(copy: copy, window: window).map { delta / $0 } ?? 0
    }

    /// The place of a scroll bar (0 at the top, 1 at the end) after `distance`; a positive one goes up,
    /// as in a scroll event. Nil when everything is visible already.
    public static func place(_ place: Double, after distance: CGFloat, visible: CGFloat, content: CGFloat) -> Double? {
        guard content - visible >= 1 else { return nil }
        return min(max(place - Double(distance / (content - visible)), 0), 1)
    }

    /// The innermost thing at `point` that `pick` accepts. `isOver` ends the search: what holds the
    /// place reached so far can still be picked.
    public static func innermost<Node, Found>(at point: CGPoint, in node: Node, frame: (Node) -> CGRect?,
                                              children: (Node) -> [Node], isOver: () -> Bool,
                                              pick: (Node) -> Found?) -> Found? {
        for child in children(node) {
            if isOver() { break }
            guard frame(child)?.contains(point) == true else { continue }
            if let found = innermost(at: point, in: child, frame: frame, children: children, isOver: isOver, pick: pick) {
                return found
            }
        }
        return pick(node)
    }
}
