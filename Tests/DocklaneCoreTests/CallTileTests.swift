import SwiftUI
import XCTest
@testable import Docklane
@testable import DocklaneCore

@MainActor
final class CallTileTests: XCTestCase {
    /// The question stands in the other app: the tile stays as it is, but for a small bell.
    func testAQuestionThatIsAskedElsewhereDoesNotGrowItsTile() throws {
        _ = NSApplication.shared
        let window = DockWindow(id: 1, pid: getpid(), bundleID: "com.example.puzzles", appName: "Puzzles", title: "Box 484",
                                bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), isOnScreen: true, isMinimized: false, spaceIDs: [])
        func mark(_ extra: String) throws -> LinkMark {
            try JSONDecoder().decode(LinkMark.self, from: Data(#"{"id":1,"state":"needs","line":"Keep the draft?","key":"q","choices":["Yes","No"]\#(extra)}"#.utf8))
        }
        let asked = try mark(""), quiet = try mark(#","quiet":true"#)
        func size(_ mark: LinkMark?, _ edge: PanelEdge, small: Bool) -> CGSize {
            NSHostingView(rootView: WindowTile(window: window, image: nil, customLabel: nil, isFocused: false, badge: nil, mark: mark,
                                               metrics: PanelMetrics(size: 0.25, small: small), edge: edge, usableFrame: .zero)).fittingSize
        }
        for edge in [PanelEdge.left, .bottom] {
            XCTAssertEqual(size(quiet, edge, small: true), size(nil, edge, small: true))
            XCTAssertEqual(size(quiet, edge, small: false), size(nil, edge, small: false))
            XCTAssertNotEqual(size(asked, edge, small: true), size(nil, edge, small: true), "asked here, it needs room")
        }
    }

    /// Every reason keeps the tile its size. With PICTURES set to a folder the tiles are written there, light and dark.
    func testATileThatCallsKeepsItsSize() throws {
        _ = NSApplication.shared
        let window = DockWindow(id: 1, pid: getpid(), bundleID: "com.example.puzzles", appName: "Puzzles", title: "Box 484, plan of the hinges",
                                bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), isOnScreen: true, isMinimized: false, spaceIDs: [])
        func tile(_ call: CallReason?, small: Bool) -> some View {
            WindowTile(window: window, image: nil, customLabel: nil, isFocused: false, call: call, badge: call == .unread ? "3" : nil,
                       metrics: PanelMetrics(size: 0.25, small: small), edge: .left, usableFrame: .zero)
        }
        let reasons: [CallReason?] = [nil] + CallReason.allCases
        for small in [true, false] {
            let sizes = reasons.map { NSHostingView(rootView: tile($0, small: small)).fittingSize }
            XCTAssertEqual(sizes, Array(repeating: sizes[0], count: sizes.count))

            guard let folder = ProcessInfo.processInfo.environment["PICTURES"] else { continue }
            let all = NSHostingView(rootView: VStack(spacing: 8) { ForEach(reasons, id: \.self) { tile($0, small: small) } }
                .padding(16).background(Color(nsColor: .windowBackgroundColor)))
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                all.appearance = NSAppearance(named: name)
                all.frame = CGRect(origin: .zero, size: all.fittingSize)
                all.layoutSubtreeIfNeeded()
                let picture = try XCTUnwrap(all.bitmapImageRepForCachingDisplay(in: all.bounds))
                all.cacheDisplay(in: all.bounds, to: picture)
                try picture.representation(using: .png, properties: [:])?
                    .write(to: URL(filePath: folder).appending(path: "calls-\(small ? "small" : "large")-\(name == .aqua ? "light" : "dark").png"))
            }
        }
    }
}
