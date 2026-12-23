import Foundation
import CoreGraphics

/// Tile and panel measurements derived from the single Size slider (0 = small, 1 = large),
/// so the panel window and the SwiftUI content always agree.
public struct PanelMetrics: Equatable, Sendable {
    /// Fixed picture width on vertical (left/right) panels.
    public let tileWidth: CGFloat
    /// Fixed picture height on horizontal (bottom) panels.
    public let tileHeight: CGFloat
    /// Tiles are only the caption row, without a picture.
    public let isSmall: Bool
    /// Row with the app icon, title and state, under the picture.
    public let captionHeight: CGFloat
    /// App icon in the caption.
    public let iconSize: CGFloat
    public let spacing: CGFloat
    public let fontSize: CGFloat
    private let smallWidth: CGFloat

    /// Room between the tiles and the panel's sides (except the one at the screen edge).
    public static let edgeInset: CGFloat = 8
    /// Margin of the picture inside its tile.
    public static let pictureInset: CGFloat = 5

    public init(size: Double, small: Bool = false) {
        let s = CGFloat(min(max(size, 0), 1))
        tileWidth = (120 + s * 240).rounded()
        tileHeight = (tileWidth * 0.6).rounded()
        isSmall = small
        captionHeight = (small ? 40 + s * 14 : 28 + s * 12).rounded()
        iconSize = (small ? 26 + s * 14 : 18 + s * 8).rounded()
        spacing = 5
        fontSize = (11 + s * 3).rounded()
        smallWidth = (132 + s * 110).rounded()
    }

    /// Whole tile: picture and caption. A minimized window has no picture; a calling one is
    /// larger along the edge.
    public func plateSize(imageSize: CGSize?, edge: PanelEdge, isCalling: Bool = false, isMinimized: Bool = false) -> CGSize {
        if isSmall {
            let row = CGSize(width: smallWidth, height: captionHeight)
            return isCalling ? Self.callingSize(row, edge: edge) : row
        }
        let margins = 2 * Self.pictureInset
        if isMinimized && !isCalling {
            return edge.isVertical ? CGSize(width: tileWidth + margins, height: captionHeight)
                : CGSize(width: tileHeight + margins, height: tileHeight + Self.pictureInset + captionHeight)
        }
        let resting = tileSize(imageSize: imageSize, edge: edge)
        let picture = isCalling ? Self.callingSize(resting, edge: edge) : resting
        return CGSize(width: picture.width + margins, height: picture.height + Self.pictureInset + captionHeight)
    }

    /// Height-to-width ratios tiles are clamped to.
    public static let minimumAspect: CGFloat = 0.4
    public static let maximumAspect: CGFloat = 1.1

    /// Pixel size to capture a window of `source` size (points) at, so that neither its
    /// panel tile nor `otherImage` (the window switcher's card) — both fill, cropping the
    /// edges — shows it larger than captured, at backing `scale`.
    /// Capturing more only costs memory.
    public func thumbnailPixelSize(for source: CGSize, edge: PanelEdge, scale: CGFloat,
                                   otherImage: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return CGSize(width: 1, height: 1) }
        let tile = tileSize(imageSize: source, edge: edge)
        let fill = max(tile.width / source.width, tile.height / source.height)
        let card = max(otherImage.width / source.width, otherImage.height / source.height)
        let factor = max(fill, card) * scale
        return CGSize(width: (source.width * factor).rounded(.up), height: (source.height * factor).rounded(.up))
    }

    /// Gap between the screen edge and the tiles: minimal, like the Dock's.
    public static let edgeGap: CGFloat = 4

    /// Space between the screen edge and the tiles: the minimal gap, plus the panel's own
    /// margin inside a background so tiles don't touch its border.
    public static func edgeSideInset(background: Bool = false) -> CGFloat {
        edgeGap + (background ? edgeInset : 0)
    }

    /// Panel depth perpendicular to its edge.
    public func thickness(for edge: PanelEdge, background: Bool = false) -> CGFloat {
        let plate = plateSize(imageSize: nil, edge: edge)
        return (edge.isVertical ? plate.width : plate.height) + Self.edgeSideInset(background: background) + Self.edgeInset
    }

    /// Tile size for an image of the given aspect ratio: vertical panels fix the width,
    /// horizontal ones the height. Extreme ratios are clamped so tiles stay usable.
    public func tileSize(imageSize: CGSize?, edge: PanelEdge) -> CGSize {
        guard let imageSize, imageSize.width > 0, imageSize.height > 0 else {
            return CGSize(width: tileWidth, height: tileHeight)
        }
        let ratio = min(max(imageSize.height / imageSize.width, Self.minimumAspect), Self.maximumAspect)
        if edge.isVertical {
            return CGSize(width: tileWidth, height: (tileWidth * ratio).rounded())
        }
        return CGSize(width: (tileHeight / ratio).rounded(), height: tileHeight)
    }

    /// A tile that calls for attention grows along the edge; across it the panel has no room.
    public static let callingScale: CGFloat = 1.35

    public static func callingSize(_ size: CGSize, edge: PanelEdge) -> CGSize {
        edge.isVertical
            ? CGSize(width: size.width, height: (size.height * callingScale).rounded())
            : CGSize(width: (size.width * callingScale).rounded(), height: size.height)
    }
}

/// Where the panel goes on one screen (Cocoa coordinates, origin bottom-left).
public struct PanelFrames: Equatable, Sendable {
    /// The panel window: only as long as its tiles, centred on the edge, so clicks beside the
    /// tiles reach the windows behind. Spans the whole edge when no content length is known.
    public let panel: CGRect
    /// Kept clear of other windows; empty when the panel auto-hides (like the Dock).
    public let reserved: CGRect
    /// What remains for other windows.
    public let usable: CGRect
}

public enum PanelLayout {
    /// Gap between the panel and windows kept clear of it.
    public static let windowGap: CGFloat = 4

    /// Room at both ends of the tiles.
    public static let endInset: CGFloat = PanelMetrics.edgeInset

    /// `contentLength` is the tiles' natural length along the edge (nil: not measured yet).
    /// Windows are kept clear of the whole edge strip, like the Dock, whatever the tiles' length.
    public static func frames(edge: PanelEdge, thickness: CGFloat, visibleFrame vf: CGRect, autoHide: Bool,
                              contentLength: CGFloat? = nil) -> PanelFrames {
        let strip: CGRect
        switch edge {
        case .left: strip = CGRect(x: vf.minX, y: vf.minY, width: thickness, height: vf.height)
        case .right: strip = CGRect(x: vf.maxX - thickness, y: vf.minY, width: thickness, height: vf.height)
        case .bottom: strip = CGRect(x: vf.minX, y: vf.minY, width: vf.width, height: thickness)
        case .top: strip = CGRect(x: vf.minX, y: vf.maxY - thickness, width: vf.width, height: thickness)
        }
        let panel = contentLength.map { fitted(strip, edge: edge, length: $0 + 2 * endInset) } ?? strip
        guard !autoHide else { return PanelFrames(panel: panel, reserved: .zero, usable: vf) }
        let panelStrip = strip

        let reserved: CGRect
        let usable: CGRect
        let s = panelStrip
        switch edge {
        case .left:
            reserved = CGRect(x: s.minX, y: s.minY, width: s.width + windowGap, height: s.height)
            usable = CGRect(x: reserved.maxX, y: vf.minY, width: vf.maxX - reserved.maxX, height: vf.height)
        case .right:
            reserved = CGRect(x: s.minX - windowGap, y: s.minY, width: s.width + windowGap, height: s.height)
            usable = CGRect(x: vf.minX, y: vf.minY, width: reserved.minX - vf.minX, height: vf.height)
        case .bottom:
            reserved = CGRect(x: s.minX, y: s.minY, width: s.width, height: s.height + windowGap)
            usable = CGRect(x: vf.minX, y: reserved.maxY, width: vf.width, height: vf.maxY - reserved.maxY)
        case .top:
            reserved = CGRect(x: s.minX, y: s.minY - windowGap, width: s.width, height: s.height + windowGap)
            usable = CGRect(x: vf.minX, y: vf.minY, width: vf.width, height: reserved.minY - vf.minY)
        }
        return PanelFrames(panel: panel, reserved: reserved, usable: usable)
    }

    /// Where a window of `size` goes to be right beside `panel`, level with the pointer. A window
    /// too large for the room left keeps its title bar on screen and slides under the panel.
    public static func originBeside(_ panel: CGRect, size: CGSize, pointer: CGPoint, edge: PanelEdge,
                                    visibleFrame vf: CGRect, gap: CGFloat = 12) -> CGPoint {
        let centredX = max(min(pointer.x - size.width / 2, vf.maxX - size.width), vf.minX)
        let centredY = min(max(pointer.y - size.height / 2, vf.minY), vf.maxY - size.height)
        switch edge {
        case .left: return CGPoint(x: max(panel.maxX, min(panel.maxX + gap, vf.maxX - size.width)), y: centredY)
        case .right: return CGPoint(x: max(panel.minX - gap - size.width, vf.minX), y: centredY)
        case .bottom: return CGPoint(x: centredX, y: min(panel.maxY + gap, vf.maxY - size.height))
        case .top: return CGPoint(x: centredX, y: panel.minY - gap - size.height)
        }
    }

    /// `length` along the edge (at most the whole strip), centred on the strip.
    static func fitted(_ strip: CGRect, edge: PanelEdge, length: CGFloat) -> CGRect {
        if edge.isVertical {
            let height = min(max(length, 0), strip.height).rounded(.up)
            return CGRect(x: strip.minX, y: (strip.midY - height / 2).rounded(), width: strip.width, height: height)
        }
        let width = min(max(length, 0), strip.width).rounded(.up)
        return CGRect(x: (strip.midX - width / 2).rounded(), y: strip.minY, width: width, height: strip.height)
    }

    /// Depth of the strip at the screen edge that reveals an auto-hidden panel: the pointer
    /// only has to get close to the edge, not hit its last pixel.
    public static let revealDepth: CGFloat = 4

    /// Height of the top-of-screen strip (inside the menu bar) that also reveals a top panel:
    /// a pointer thrown upward stops there, often without touching the strip below the bar.
    public static let menuBarRevealDepth: CGFloat = 2

    /// Every area that reveals an auto-hidden panel. For the top edge that is the strip below
    /// the menu bar and, when a menu bar is shown, the topmost pixels of the screen, both
    /// limited to the panel's stretch so menus and status items stay reachable.
    /// `otherScreens`: the other displays. Where one of them touches this edge the pointer
    /// passes straight through to it, so that stretch reveals nothing.
    public static func revealZones(edge: PanelEdge, screenFrame f: CGRect, visibleFrame: CGRect? = nil,
                                   panel: CGRect? = nil, otherScreens: [CGRect] = []) -> [CGRect] {
        let zone = revealZone(edge: edge, screenFrame: f, visibleFrame: visibleFrame, panel: panel)
        var zones = [zone]
        if edge == .top, let visibleFrame, visibleFrame.maxY < f.maxY - menuBarRevealDepth {
            // The pointer's topmost position is reported as y == maxY, which CGRect.contains
            // leaves out; reach one point past it.
            zones.append(CGRect(x: zone.minX, y: f.maxY - menuBarRevealDepth, width: zone.width, height: menuBarRevealDepth + 1))
        }
        let shared = sharedStretches(edge: edge, screenFrame: f, otherScreens: otherScreens)
        guard !shared.isEmpty else { return zones }
        return zones.flatMap { zone in
            let along = edge.isVertical ? (zone.minY, zone.maxY) : (zone.minX, zone.maxX)
            return subtract(along, shared).map { start, end in
                edge.isVertical
                    ? CGRect(x: zone.minX, y: start, width: zone.width, height: end - start)
                    : CGRect(x: start, y: zone.minY, width: end - start, height: zone.height)
            }
        }
    }

    /// Stretches of `edge` (as ranges along it) where another display adjoins this one.
    static func sharedStretches(edge: PanelEdge, screenFrame f: CGRect, otherScreens: [CGRect]) -> [(CGFloat, CGFloat)] {
        let tolerance: CGFloat = 0.5
        return otherScreens.compactMap { other in
            let touches: Bool
            switch edge {
            case .left: touches = abs(other.maxX - f.minX) <= tolerance
            case .right: touches = abs(other.minX - f.maxX) <= tolerance
            case .bottom: touches = abs(other.maxY - f.minY) <= tolerance
            case .top: touches = abs(other.minY - f.maxY) <= tolerance
            }
            guard touches else { return nil }
            let start = edge.isVertical ? max(f.minY, other.minY) : max(f.minX, other.minX)
            let end = edge.isVertical ? min(f.maxY, other.maxY) : min(f.maxX, other.maxX)
            return end > start ? (start, end) : nil
        }
    }

    /// `range` minus every range in `cuts`, as the pieces left over.
    static func subtract(_ range: (CGFloat, CGFloat), _ cuts: [(CGFloat, CGFloat)]) -> [(CGFloat, CGFloat)] {
        var pieces = [range]
        for cut in cuts {
            pieces = pieces.flatMap { piece -> [(CGFloat, CGFloat)] in
                guard cut.1 > piece.0, cut.0 < piece.1 else { return [piece] }
                var left: [(CGFloat, CGFloat)] = []
                if cut.0 > piece.0 { left.append((piece.0, cut.0)) }
                if cut.1 < piece.1 { left.append((cut.1, piece.1)) }
                return left
            }
        }
        return pieces
    }

    /// Strip at the screen edge that reveals an auto-hidden panel. For the top edge it sits
    /// right below the menu bar (`visibleFrame`), so the menu bar keeps working. With a `panel`
    /// frame it covers only the panel's stretch of the edge, like the Dock's.
    public static func revealZone(edge: PanelEdge, screenFrame f: CGRect, visibleFrame: CGRect? = nil,
                                  panel: CGRect? = nil) -> CGRect {
        let depth = revealDepth
        let zone: CGRect
        switch edge {
        case .left: zone = CGRect(x: f.minX, y: f.minY, width: depth, height: f.height)
        case .right: zone = CGRect(x: f.maxX - depth, y: f.minY, width: depth, height: f.height)
        case .bottom: zone = CGRect(x: f.minX, y: f.minY, width: f.width, height: depth)
        case .top:
            let top = (visibleFrame ?? f).maxY
            // With no menu bar the strip is the screen's top, whose last row reports y == maxY.
            let reach: CGFloat = top >= f.maxY ? 1 : 0
            zone = CGRect(x: f.minX, y: top - depth, width: f.width, height: depth + reach)
        }
        guard let panel else { return zone }
        if edge.isVertical {
            return CGRect(x: zone.minX, y: panel.minY, width: zone.width, height: panel.height)
        }
        return CGRect(x: panel.minX, y: zone.minY, width: panel.width, height: zone.height)
    }

    /// When an auto-hidden panel that was revealed at `revealedAt` may hide again, given that
    /// the pointer left it at `leftAt`: it stays at least `minimumVisible`, and after that
    /// `delay` past the moment the pointer left.
    public static func hideDeadline(revealedAt: Date, leftAt: Date, minimumVisible: TimeInterval,
                                    delay: TimeInterval) -> Date {
        max(revealedAt.addingTimeInterval(minimumVisible), leftAt.addingTimeInterval(delay))
    }
}
