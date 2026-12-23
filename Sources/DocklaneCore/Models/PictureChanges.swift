import CoreGraphics
import Foundation

/// A window's picture as a small grid of grey values: enough to tell which parts changed since
/// the user last looked, too coarse to read. Kept in memory only.
public struct PictureGrid: Equatable, Sendable {
    static let columns = 48
    static let rows = 192

    /// Row by row from the top.
    let pixels: [UInt8]
    let aspect: CGFloat

    init(pixels: [UInt8], aspect: CGFloat) {
        self.pixels = pixels
        self.aspect = aspect
    }

    public init?(_ image: CGImage) {
        guard let context = CGContext(data: nil, width: Self.columns, height: Self.rows, bitsPerComponent: 8,
                                      bytesPerRow: Self.columns, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: Self.columns, height: Self.rows))
        guard let data = context.data else { return nil }
        pixels = [UInt8](UnsafeRawBufferPointer(start: data, count: Self.columns * Self.rows))
        aspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
    }
}

/// Which parts of a window's picture are new. Pure, unit tested.
public enum PictureChanges {
    /// Content that stands still is captured the same every time: a small difference is real.
    static let tolerance = 4
    /// Scrolled content lands between two rows of the grid, so it only matches roughly.
    static let scrolledTolerance = 10
    /// With more than this much new, pointing at it says nothing.
    static let mostOfPicture: CGFloat = 0.7
    /// Changes are gathered in blocks of this many cells.
    private static let block = (columns: 3, rows: 12)

    /// Areas of `new` that `old` did not show, as fractions of the picture from its top left.
    /// Content that only scrolled up or down (a chat, a terminal) is not new.
    public static func areas(from old: PictureGrid, to new: PictureGrid) -> [CGRect] {
        guard abs(old.aspect - new.aspect) < 0.02 else { return [] }
        let (changed, isScrolled) = unexplained(old, new)
        // A lone cell is a cursor; after scrolling, thin leftovers are edges that fell between rows.
        let boxes = merged(blocks(of: changed, atLeast: isScrolled ? 9 : 3))
        let covered = boxes.reduce(0) { $0 + $1.width * $1.height }
        return covered > mostOfPicture ? [] : boxes
    }

    /// Cells that differ, less those the best scroll distance accounts for.
    private static func unexplained(_ old: PictureGrid, _ new: PictureGrid) -> (cells: [Int], isScrolled: Bool) {
        let columns = PictureGrid.columns, count = old.pixels.count
        return old.pixels.withUnsafeBufferPointer { before in
            new.pixels.withUnsafeBufferPointer { after in
                let changed = (0..<count).filter { abs(Int(after[$0]) - Int(before[$0])) > tolerance }
                /// Whether the old picture had nothing like `cell` around `source`.
                func differs(_ cell: Int, _ source: Int) -> Bool {
                    guard source >= 0, source < count else { return true }
                    let value = Int(after[cell]), here = Int(before[source])
                    let above = source >= columns ? Int(before[source - columns]) : here
                    let below = source + columns < count ? Int(before[source + columns]) : here
                    return value < min(here, above, below) - scrolledTolerance || value > max(here, above, below) + scrolledTolerance
                }
                // Scrolling moves a tall part. For less, another line of text would pass as the same.
                guard Set(changed.map { $0 / columns }).count >= PictureGrid.rows / 4 else { return (changed, false) }
                var best = changed
                for distance in 1..<(PictureGrid.rows * 3 / 4) where !best.isEmpty {
                    for shift in [distance * columns, -distance * columns] {
                        let left = changed.filter { differs($0, $0 + shift) }
                        if left.count < best.count { best = left }
                    }
                }
                // A shift that explains only a little is chance (blank areas match anywhere).
                return best.count * 4 < changed.count ? (best, true) : (changed, false)
            }
        }
    }

    private static func blocks(of cells: [Int], atLeast minimum: Int) -> [CGRect] {
        let width = 1 / CGFloat(PictureGrid.columns), height = 1 / CGFloat(PictureGrid.rows)
        let groups = Dictionary(grouping: cells) { cell in
            cell / PictureGrid.columns / block.rows * PictureGrid.columns + cell % PictureGrid.columns / block.columns
        }
        return groups.sorted { $0.key < $1.key }.filter { $0.value.count >= minimum }.map { _, cells in
            cells.reduce(CGRect.null) { box, cell in
                box.union(CGRect(x: CGFloat(cell % PictureGrid.columns) * width, y: CGFloat(cell / PictureGrid.columns) * height,
                                 width: width, height: height))
            }
        }
    }

    /// Joins boxes that all but touch, until none do.
    private static func merged(_ boxes: [CGRect]) -> [CGRect] {
        var result: [CGRect] = []
        for box in boxes {
            var joined = box
            while let index = result.firstIndex(where: { $0.insetBy(dx: -0.045, dy: -0.03).intersects(joined) }) {
                joined = joined.union(result.remove(at: index))
            }
            result.append(joined)
        }
        return result
    }
}
