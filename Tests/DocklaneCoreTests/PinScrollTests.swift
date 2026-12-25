import XCTest
@testable import Docklane
@testable import DocklaneCore

@MainActor
final class PinScrollTests: XCTestCase {
    private let window = CGSize(width: 1600, height: 1000)
    private let copy = CGSize(width: 320, height: 200)

    func testAPointOfTheCopyIsAPointOfTheWindow() {
        XCTAssertEqual(PinScroll.point(CGPoint(x: 160, y: 50), copy: copy, window: window), CGPoint(x: 800, y: 250))
        XCTAssertEqual(PinScroll.point(.zero, copy: copy, window: window), .zero)
        // A very flat window has bars above and below it in the copy.
        let flat = CGSize(width: 1600, height: 500), tall = CGSize(width: 320, height: 200)
        XCTAssertEqual(PinScroll.point(CGPoint(x: 0, y: 50), copy: tall, window: flat), .zero)
        XCTAssertNil(PinScroll.point(CGPoint(x: 10, y: 49), copy: tall, window: flat))
        XCTAssertNil(PinScroll.point(CGPoint(x: 10, y: 151), copy: tall, window: flat))
        XCTAssertNil(PinScroll.point(.zero, copy: copy, window: .zero))
    }

    func testHowFarAnEventGoes() {
        XCTAssertEqual(PinScroll.distance(3, isPrecise: true, copy: copy, window: window), 15, accuracy: 0.001)
        XCTAssertEqual(PinScroll.distance(-2, isPrecise: false, copy: copy, window: window), -80)
        XCTAssertEqual(PinScroll.distance(3, isPrecise: true, copy: .zero, window: window), 0)
    }

    func testThePlaceOfTheBar() throws {
        XCTAssertEqual(try XCTUnwrap(PinScroll.place(0.5, after: -100, visible: 1000, content: 2000)), 0.6, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(PinScroll.place(0.5, after: 100, visible: 1000, content: 2000)), 0.4, accuracy: 0.001)
        XCTAssertEqual(PinScroll.place(0.95, after: -9000, visible: 1000, content: 2000), 1)
        XCTAssertEqual(PinScroll.place(0.05, after: 9000, visible: 1000, content: 2000), 0)
        XCTAssertNil(PinScroll.place(0, after: -10, visible: 1000, content: 1000))
    }

    private struct Node {
        var name = ""
        var frame: CGRect?
        var children: [Node] = []
    }

    private func innermost(_ x: CGFloat, _ y: CGFloat, _ root: Node, looks: Int = 100) -> String? {
        var left = looks
        return PinScroll.innermost(at: CGPoint(x: x, y: y), in: root, frame: \.frame, children: \.children, isOver: {
            left -= 1
            return left < 0
        }, pick: { $0.name.hasPrefix("scroll") ? $0.name : nil })
    }

    func testTheInnermostScrollAreaUnderThePointCounts() {
        let inner = Node(name: "scroll list", frame: CGRect(x: 0, y: 0, width: 50, height: 100), children: [Node(frame: CGRect(x: 0, y: 0, width: 50, height: 900))])
        let outer = Node(name: "scroll page", frame: CGRect(x: 0, y: 0, width: 100, height: 100), children: [Node(name: "no frame"), inner])
        let root = Node(name: "window", frame: CGRect(x: 0, y: 0, width: 200, height: 100), children: [Node(frame: CGRect(x: 0, y: 0, width: 100, height: 100), children: [outer])])
        XCTAssertEqual(innermost(10, 10, root), "scroll list")
        XCTAssertEqual(innermost(70, 10, root), "scroll page")
        XCTAssertNil(innermost(150, 10, root))
        XCTAssertEqual(innermost(10, 10, root, looks: 3), "scroll page", "out of time inside the page")
        XCTAssertNil(innermost(10, 10, root, looks: 0))
    }

    /// An app with one scroll bar. `obeys`: it moves when it says so.
    private final class FakeApp {
        var place: Double? = 0.5
        var obeys = true
        var accepts = true
        var writes = 0
        var looks = 0
        var refusals = 0

        @MainActor func scroller(hasBar: Bool = true) -> PinScroller {
            PinScroller { _ in
                self.looks += 1
                return !hasBar ? nil : ScrollBar(visible: 1000, content: 2000) { self.place } write: {
                    self.writes += 1
                    if self.accepts && self.obeys { self.place = $0 }
                    return self.accepts
                }
            } refuse: {
                self.refusals += 1
            }
        }
    }

    func testEventsAreSentTogetherAndLookedUpOncePerScroll() throws {
        let app = FakeApp(), scroller = app.scroller()
        XCTAssertTrue(scroller.scroll(-50, at: .zero, time: 1))
        XCTAssertTrue(scroller.scroll(-50, at: .zero, time: 1.01))
        scroller.flush()
        XCTAssertEqual(try XCTUnwrap(app.place), 0.6, accuracy: 0.001)
        XCTAssertEqual([app.writes, app.looks, app.refusals], [1, 1, 0])
        scroller.flush()
        XCTAssertEqual(app.writes, 1, "nothing new to send")
        _ = scroller.scroll(-50, at: .zero, time: 2)
        XCTAssertEqual(app.looks, 2, "a new scroll")
    }

    func testAnAppThatCannotScrollIsSaidOncePerScroll() {
        let app = FakeApp(), scroller = app.scroller(hasBar: false)
        for step in 0..<10 { XCTAssertFalse(scroller.scroll(-50, at: .zero, time: 1 + Double(step) / 60)) }
        scroller.flush()
        XCTAssertEqual([app.looks, app.refusals], [1, 1])
        XCTAssertFalse(scroller.scroll(-50, at: nil, time: 5), "beside the picture")
        XCTAssertEqual([app.looks, app.refusals], [1, 2])
    }

    func testAnAppThatSaysNoOrDoesNothingIsLeftAlone() {
        func writes(_ change: (FakeApp) -> Void) -> [Int] {
            let app = FakeApp(), scroller = app.scroller()
            change(app)
            for step in 0..<30 {
                _ = scroller.scroll(-10, at: .zero, time: 1 + Double(step) / 30)
                scroller.flush()
            }
            return [app.writes, app.refusals]
        }
        XCTAssertEqual(writes { $0.accepts = false }, [1, 1])
        XCTAssertEqual(writes { $0.obeys = false }, [5, 1])
        XCTAssertEqual(writes { $0.place = nil }, [0, 1])
        XCTAssertEqual(writes { $0.place = 1 }, [0, 0], "at its end is no refusal")
    }

    func testItIsOffUntilTheUserTurnsItOn() {
        XCTAssertEqual(UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)["scrollInPins"] as? Bool ?? AppSettings.shared.scrollInPins, false)
    }
}
