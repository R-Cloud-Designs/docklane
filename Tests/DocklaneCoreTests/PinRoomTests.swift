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
        // The whole right half: the left side is left, above what stands there.
        let taken = [CGRect(x: 900, y: 0, width: 900, height: 1100), CGRect(x: 0, y: 0, width: 200, height: 500)]
        let left = try XCTUnwrap(PinRoom.place(for: pin, avoiding: taken, in: area))
        XCTAssertEqual(left.x, 16)
        XCTAssertTrue((500...516).contains(left.y))
    }

    func testThereIsNoPlaceBesideAWindowThatFillsTheScreen() {
        XCTAssertNil(PinRoom.place(for: pin, avoiding: [area], in: area))
        XCTAssertNil(PinRoom.place(for: pin, avoiding: [], in: CGRect(x: 0, y: 0, width: 300, height: 1100)))
    }
}
