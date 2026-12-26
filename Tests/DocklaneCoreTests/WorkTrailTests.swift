import XCTest
@testable import DocklaneCore

final class WorkTrailTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var trail = WorkTrail()

    override func setUp() { trail = WorkTrail() }

    /// The user is at work in `window` from `from` to `to`, looked at every 2 s.
    private func work(_ window: WindowNumber, _ from: Int, _ to: Int) {
        for second in stride(from: from, through: to, by: 2) {
            XCTAssertNil(trail.tick(window: window, idle: 1, isAway: false, at: at(second)))
        }
    }

    private func at(_ second: Int) -> Date { start.addingTimeInterval(TimeInterval(second)) }

    func testAfterABreakTheLastWindowsAreToldOnce() {
        work(1, 0, 60)
        work(2, 62, 70)
        work(3, 72, 120)
        // The screen stays on; the user is gone.
        for second in stride(from: 122, through: 1200, by: 2) {
            XCTAssertNil(trail.tick(window: 3, idle: TimeInterval(second - 119), isAway: false, at: at(second)))
        }
        let visits = trail.tick(window: 3, idle: 0.5, isAway: false, at: at(1202))
        XCTAssertEqual(visits?.map(\.window), [3, 1], "8 seconds in window 2 is no work")
        XCTAssertNil(trail.tick(window: 3, idle: 0.5, isAway: false, at: at(1204)), "only once")
    }

    func testALockedMacIsABreakAndTheCardWaitsForTheUnlock() {
        work(1, 0, 60)
        XCTAssertNil(trail.tick(window: 1, idle: 0, isAway: true, at: at(900)), "typing the password")
        XCTAssertEqual(trail.tick(window: 1, idle: 1, isAway: false, at: at(904))?.map(\.window), [1])
    }

    func testAShortPauseIsNoBreak() {
        work(1, 0, 60)
        XCTAssertNil(trail.tick(window: 1, idle: 1, isAway: false, at: at(600)))
    }

    func testWithoutWorkBeforeItThereIsNothingToTell() {
        XCTAssertNil(trail.tick(window: 1, idle: 1, isAway: false, at: at(0)))
        XCTAssertNil(trail.tick(window: 1, idle: 1, isAway: false, at: at(5000)))
    }
}
