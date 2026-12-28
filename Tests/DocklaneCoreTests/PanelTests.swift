import AppKit
import XCTest
@testable import Docklane
@testable import DocklaneCore

/// The real panels on the real screen, for a moment, with made-up windows.
@MainActor
final class PanelTests: XCTestCase {
    private var area: CGRect { NSScreen.main?.visibleFrame ?? .zero }

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.main == nil, "no screen")
    }

    override func tearDown() async throws { LivePins.shared.windowsChanged([]) }

    private func window(_ id: WindowNumber) -> DockWindow {
        DockWindow(id: id, pid: getpid(), bundleID: "com.example.puzzles", appName: "Puzzles", title: "Box \(id)",
                   bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), isOnScreen: true, isMinimized: false, spaceIDs: [])
    }

    private func pin(_ id: WindowNumber) throws -> LivePinPanel {
        LivePins.shared.toggle(window(id))
        return try XCTUnwrap(LivePins.shared.pins[id])
    }

    private func wait(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    func testAPinSlidesAwayAndBackOnTheScreen() async throws {
        let pin = try pin(900_001), home = pin.frame
        let work = home.insetBy(dx: -40, dy: -40)
        LivePins.shared.makeRoom(for: [work], beside: [])
        try await wait(0.5)
        XCTAssertFalse(pin.frame.intersects(work))
        XCTAssertTrue(area.contains(pin.frame))
        XCTAssertEqual(pin.frame.size, home.size)
        XCTAssertEqual(pin.alphaValue, 1)
        LivePins.shared.makeRoom(for: [], beside: [])
        try await wait(0.5)
        XCTAssertEqual(pin.frame, home)
    }

    func testTwoPinsNeverSlideToTheSamePlace() async throws {
        let pins = [try pin(900_001), try pin(900_002)], homes = pins.map(\.frame)
        // The lower part of the screen: the nearest free place is the same one for both.
        let work = CGRect(x: area.minX, y: area.minY, width: area.width, height: homes[0].union(homes[1]).maxY - area.minY + 20)
        LivePins.shared.makeRoom(for: [work], beside: [])
        try await wait(0.5)
        XCTAssertFalse(pins.contains { $0.frame.intersects(work) })
        XCTAssertFalse(pins[0].frame.intersects(pins[1].frame), "\(pins.map(\.frame))")
        LivePins.shared.makeRoom(for: [], beside: [])
        try await wait(0.5)
        XCTAssertEqual(pins.map(\.frame), homes)
    }

    func testAWindowMayCloseWhileItsPinIsOnTheWay() async throws {
        for round in 0..<20 {
            let id = WindowNumber(900_100 + round), other = try pin(900_050)
            var moving: LivePinPanel? = try pin(id)
            let work = moving!.frame.insetBy(dx: -20, dy: -20)
            LivePins.shared.makeRoom(for: [work], beside: [])
            try await wait(0.01 * Double(round))
            LivePins.shared.windowsChanged([window(900_050)])
            XCTAssertNil(LivePins.shared.pins[id])
            XCTAssertFalse(try XCTUnwrap(moving).isVisible)
            LivePins.shared.makeRoom(for: [], beside: [])
            moving = nil
            try await wait(0.3)
            XCTAssertTrue(other.isVisible)
            LivePins.shared.windowsChanged([])
        }
    }

    func testAClosedPinLeavesTheMemory() async throws {
        weak var pin: LivePinPanel?
        for _ in 0..<5 {
            try autoreleasepool {
                pin = try self.pin(900_001)
                LivePins.shared.makeRoom(for: [area], beside: [])
                LivePins.shared.windowsChanged([])
            }
            try await wait(0.4)
        }
        XCTAssertNil(pin)
    }

    func testAPinWithNoPlaceFadesAndComesBack() async throws {
        let pin = try pin(900_001), home = pin.frame
        LivePins.shared.makeRoom(for: [area], beside: [])
        try await wait(0.4)
        XCTAssertFalse(pin.isVisible)
        // Back and away again before the fade is over.
        LivePins.shared.makeRoom(for: [], beside: [])
        LivePins.shared.makeRoom(for: [area], beside: [])
        LivePins.shared.makeRoom(for: [], beside: [])
        try await wait(0.4)
        XCTAssertTrue(pin.isVisible)
        XCTAssertEqual(pin.alphaValue, 1)
        XCTAssertEqual(pin.frame, home)
    }

    func testPinsOfAScreenThatIsGoneComeToTheOneThatIsThere() async throws {
        let pins = [try pin(900_001), try pin(900_002)]
        for pin in pins { pin.setFrameOrigin(CGPoint(x: area.maxX + 5000, y: area.maxY + 5000)) }
        // One of them is on its way when the screen goes.
        LivePins.shared.makeRoom(for: [pins[0].frame], beside: [])
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        try await wait(0.5)
        for pin in pins { XCTAssertTrue(area.contains(pin.frame) && pin.isVisible, "\(pin.frame)") }
        XCTAssertFalse(pins[0].frame.intersects(pins[1].frame), "\(pins.map(\.frame))")
    }

    func testPinsComeBackAfterARestart() async throws {
        let pins = [try pin(900_001), try pin(900_002)]
        let place = CGRect(x: area.minX + 40, y: area.minY + 40, width: 240, height: 160)
        pins[0].setFrame(place, display: true)
        // One makes room when Docklane ends: its own place counts.
        LivePins.shared.makeRoom(for: [place], beside: [])
        XCTAssertEqual(pins[0].home.origin, place.origin)
        LivePins.shared.toggle(window(900_003))
        let kept = UserDefaults.standard.data(forKey: "pins")
        LivePins.shared.windowsChanged([])
        XCTAssertTrue(LivePins.shared.pins.isEmpty)
        UserDefaults.standard.set(kept, forKey: "pins")

        LivePins.shared.restore(among: [window(900_001), window(900_003)])
        XCTAssertEqual(Set(LivePins.shared.pins.keys), [900_001, 900_003], "the window of the other one closed meanwhile")
        let back = try XCTUnwrap(LivePins.shared.pins[900_001])
        XCTAssertEqual(back.frame.origin, place.origin)
        XCTAssertEqual(back.frame.width, 240)
        try await wait(0.3)
        XCTAssertTrue(back.isVisible && back.isLive)
        LivePins.shared.windowsChanged([])
        LivePins.shared.restore(among: [window(900_001)])
        XCTAssertTrue(LivePins.shared.pins.isEmpty, "one that was closed stays closed")
    }

    func testTheCardNamesOnlyTheAppOfAPrivateWindow() {
        XCTAssertEqual(ReturnView.Row(window: window(1), last: Date(), hidesTitle: true).name, "Puzzles")
        XCTAssertEqual(ReturnView.Row(window: window(1), last: Date()).name, "Box 1")
    }

    func testAPinRecordsNothingWhileTheScreenIsLockedOrAsleep() async throws {
        defer { WindowEngine.shared.isPaused = false }
        let pin = try pin(900_001), home = pin.frame
        XCTAssertTrue(pin.isLive)
        for _ in 0..<3 {
            WindowEngine.shared.isPaused = true
            try await wait(0.1)
            XCTAssertFalse(pin.isLive)
            XCTAssertTrue(pin.isVisible)
            WindowEngine.shared.isPaused = false
            try await wait(0.1)
            XCTAssertTrue(pin.isLive)
        }
        XCTAssertEqual(pin.frame, home)
        // Closed while locked: it does not start again.
        WindowEngine.shared.isPaused = true
        try await wait(0.1)
        LivePins.shared.windowsChanged([])
        WindowEngine.shared.isPaused = false
        try await wait(0.1)
        XCTAssertFalse(pin.isLive)
    }

    func testTheCardAfterABreakShowsAndLeaves() async throws {
        let rows = (1...3).map { ReturnView.Row(window: window(WindowNumber($0)), last: Date(timeIntervalSinceNow: -900)) }
        let screen = try XCTUnwrap(NSScreen.main), card = ReturnCard.shared
        card.show(rows, on: screen)
        let first = try XCTUnwrap(card.panel)
        try await wait(0.4)
        XCTAssertTrue(first.isVisible)
        XCTAssertEqual(first.alphaValue, 1)
        XCTAssertTrue(area.contains(first.frame), "\(first.frame)")
        // A second break while it still shows, and a question that takes it away.
        card.show(Array(rows.prefix(1)), on: screen)
        let second = try XCTUnwrap(card.panel)
        XCTAssertFalse(first.isVisible)
        card.hide()
        card.hide()
        XCTAssertNil(card.panel)
        try await wait(0.4)
        XCTAssertFalse(second.isVisible)
    }
}
