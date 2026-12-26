import SwiftUI
import XCTest
@testable import Docklane
@testable import DocklaneCore

@MainActor
final class ReturnCardTests: XCTestCase {
    /// The card with made-up windows. With PICTURES set to a folder it is written there, light and dark.
    func testTheCardKeepsItsWidthAndShowsEveryRow() throws {
        _ = NSApplication.shared
        func row(_ id: WindowNumber, _ title: String, _ ago: TimeInterval) -> ReturnView.Row {
            let window = DockWindow(id: id, pid: getpid(), bundleID: "com.example.puzzles", appName: "Puzzles", title: title,
                                    bounds: .zero, isOnScreen: true, isMinimized: false, spaceIDs: [])
            return .init(window: window, last: Date(timeIntervalSinceNow: -ago))
        }
        let rows = [row(1, "Box 484, plan of the hinges", 1500), row(2, "A long title about ten puzzle boxes that has no room in one line", 5400), row(3, "Notes", 90_000)]
        func card(_ rows: [ReturnView.Row]) -> NSHostingView<ReturnView> { NSHostingView(rootView: ReturnView(rows: rows, open: { _ in }, onHover: { _ in })) }
        let three = card(rows), one = card(Array(rows.prefix(1)))
        XCTAssertEqual(three.fittingSize.width, 400)
        XCTAssertEqual(one.fittingSize.width, 400)
        XCTAssertGreaterThan(three.fittingSize.height, one.fittingSize.height + 60)

        guard let folder = ProcessInfo.processInfo.environment["PICTURES"] else { return }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            three.appearance = NSAppearance(named: name)
            three.frame = CGRect(origin: .zero, size: three.fittingSize)
            three.layoutSubtreeIfNeeded()
            let picture = try XCTUnwrap(three.bitmapImageRepForCachingDisplay(in: three.bounds))
            three.cacheDisplay(in: three.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "card-\(name == .aqua ? "light" : "dark").png"))
        }
    }
}
