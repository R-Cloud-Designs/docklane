import XCTest
@testable import DocklaneCore

final class PinRoomTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 1800, height: 1100)
    private let pin = CGRect(x: 1464, y: 16, width: 320, height: 200)

    func testAPinGoesToTheNearestFreePlaceAtASide() throws {
        // The window covers the lower right part of the screen.
        let low = try XCTUnwrap(PinRoom.place(for: pin, avoiding: [CGRect(x: 900, y: 0, width: 900, height: 600)], in: area))
        XCTAssertEqual(low.x, 1464, "straight up is nearer than the other side")
        XCTAssertTrue((600...616).contains(low.y))
        // No room between the two: the left side is left, above what stands there.
        let taken = [CGRect(x: 500, y: 0, width: 1300, height: 1100), CGRect(x: 0, y: 0, width: 200, height: 500)]
        let left = try XCTUnwrap(PinRoom.place(for: pin, avoiding: taken, in: area))
        XCTAssertTrue((16...164).contains(left.x))
        XCTAssertTrue((500...516).contains(left.y))
    }

    func testAPinGoesBetweenThePanelAndTheWindow() {
        // The panel fills the left side, the window the right side.
        let panel = CGRect(x: 0, y: 0, width: 241, height: 1100), window = CGRect(x: 1013, y: 0, width: 787, height: 1100)
        XCTAssertEqual(PinRoom.place(for: pin, avoiding: [window, panel], in: area), CGPoint(x: 677, y: 16), "beside the window")
        let wide = CGRect(x: 570, y: 0, width: 1230, height: 1100)
        XCTAssertNil(PinRoom.place(for: pin, avoiding: [wide, panel], in: area), "too narrow")
    }

    func testAPinGoesBackToItsOwnPlaceAlsoWhenTheWorkStartsAgainOnTheWay() {
        let work = [CGRect(x: 900, y: 0, width: 900, height: 600)]
        var room = PinRoom(), frame = pin
        func ask(_ work: [CGRect]) -> CGPoint? { room.origin(for: frame, avoiding: work, beside: [], in: area) }

        XCTAssertEqual(ask([]), pin.origin, "nothing in the way")
        let aside = ask(work)
        XCTAssertNotEqual(aside, pin.origin)
        frame.origin = aside!
        room.arrived(at: aside!)
        XCTAssertEqual(ask(work), aside, "it stays there")

        // The work stops, the pin is halfway back, the work starts again.
        XCTAssertEqual(ask([]), pin.origin)
        frame.origin.y = (aside!.y + pin.minY) / 2
        XCTAssertEqual(ask(work), aside)
        XCTAssertEqual(room.home, pin.origin, "not the place on the way")
        XCTAssertEqual(ask([]), pin.origin)
        XCTAssertNil(room.home)
    }

    func testAPinWithoutAPlaceKeepsItsOwn() {
        var room = PinRoom()
        XCTAssertNil(room.origin(for: pin, avoiding: [area], beside: [], in: area))
        XCTAssertEqual(room.origin(for: pin, avoiding: [], beside: [], in: area), pin.origin)
        // Another pin stands above it: not on top of that one.
        let other = CGRect(x: 1464, y: 600, width: 320, height: 400)
        XCTAssertEqual(room.origin(for: pin, avoiding: [CGRect(x: 900, y: 0, width: 900, height: 600)], beside: [other], in: area)?.x, 1128,
                       "above the window, beside the other pin")
    }

    func testACardIsNoSheetAsLargeAsTheScreen() {
        let screens = [CGSize(width: 1800, height: 1169), CGSize(width: 1200, height: 900)]
        func isCard(_ width: CGFloat, _ height: CGFloat) -> Bool { WindowFilter.isCard(CGSize(width: width, height: height), on: screens) }
        XCTAssertTrue(isCard(700, 420))
        XCTAssertTrue(isCard(400, 1000), "tall, not wide")
        XCTAssertFalse(isCard(1800, 1130), "a see-through sheet")
        XCTAssertFalse(isCard(1200, 860), "on the other screen")
        XCTAssertFalse(isCard(95, 24), "in the menu bar")
    }

    func testThereIsNoPlaceBesideAWindowThatFillsTheScreen() {
        XCTAssertNil(PinRoom.place(for: pin, avoiding: [area], in: area))
        XCTAssertNil(PinRoom.place(for: pin, avoiding: [], in: CGRect(x: 0, y: 0, width: 300, height: 1100)))
    }
}
