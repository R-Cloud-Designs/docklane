import CoreGraphics
import XCTest
@testable import DocklaneCore

private func window(
    _ id: WindowNumber,
    _ bundleID: String,
    minimized: Bool = false
) -> DockWindow {
    DockWindow(
        id: id, pid: 1, bundleID: bundleID, appName: bundleID, title: "",
        bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
        isOnScreen: !minimized, isMinimized: minimized
    )
}

private func makeRecord(
    _ id: WindowNumber,
    pid: pid_t = 10,
    title: String = "Doc",
    size: CGSize = CGSize(width: 800, height: 600),
    layer: Int = 0,
    onScreen: Bool = true
) -> WindowRecord {
    WindowRecord(id: id, pid: pid, title: title, bounds: CGRect(origin: .zero, size: size),
                 layer: layer, alpha: 1, isOnScreen: onScreen)
}

final class WindowFilterTests: XCTestCase {
    private let apps: Set<pid_t> = [10]

    func testAcceptsNormalWindow() {
        XCTAssertTrue(WindowFilter.isUserWindow(makeRecord(1), ownPID: 99, regularApps: apps))
    }

    func testRejectsOwnWindowsOtherLayersAndBackgroundApps() {
        XCTAssertFalse(WindowFilter.isUserWindow(makeRecord(1, pid: 99), ownPID: 99, regularApps: [10, 99]))
        XCTAssertFalse(WindowFilter.isUserWindow(makeRecord(1, layer: 3), ownPID: 99, regularApps: apps))
        XCTAssertFalse(WindowFilter.isUserWindow(makeRecord(1, pid: 11), ownPID: 99, regularApps: apps))
    }

    func testRejectsThinHelperStrips() {
        // Chrome's full-screen toolbar surfaces
        XCTAssertFalse(WindowFilter.isUserWindow(makeRecord(1, size: CGSize(width: 1800, height: 81)), ownPID: 99, regularApps: apps))
        XCTAssertFalse(WindowFilter.isUserWindow(makeRecord(1, size: CGSize(width: 1800, height: 149)), ownPID: 99, regularApps: apps))
    }

    func testOffScreenNeedsATitle() {
        XCTAssertTrue(WindowFilter.isUserWindow(makeRecord(1, onScreen: false), ownPID: 99, regularApps: apps))
        XCTAssertFalse(WindowFilter.isUserWindow(makeRecord(1, title: "", onScreen: false), ownPID: 99, regularApps: apps))
        XCTAssertTrue(WindowFilter.isUserWindow(makeRecord(1, title: "", onScreen: true), ownPID: 99, regularApps: apps))
    }

    func testOffScreenDuplicatesAreRemovedOnScreenKept() {
        let records = [makeRecord(1, onScreen: false), makeRecord(2, onScreen: false), makeRecord(3), makeRecord(4)]
        XCTAssertEqual(WindowFilter.resolving(records, located: [1, 2, 3, 4], minimized: []).map(\.id), [1, 3, 4])
    }

    func testSameTitleAtDifferentPositionsAreTwoWindows() {
        let first = makeRecord(1, title: "New Incognito Tab", onScreen: false)
        let second = WindowRecord(id: 2, pid: 10, title: "New Incognito Tab",
                                  bounds: CGRect(x: 22, y: 22, width: 800, height: 600),
                                  layer: 0, alpha: 1, isOnScreen: false)
        XCTAssertEqual(WindowFilter.resolving([first, second], located: [1, 2], minimized: []).map(\.id), [1, 2])
    }

    func testIdenticalWindowsOnDifferentDesktopsAreTwoWindows() {
        let records = [makeRecord(1, onScreen: false), makeRecord(2, onScreen: false)]
        XCTAssertEqual(WindowFilter.resolving(records, located: [1, 2], minimized: [],
                                              spacesOf: [1: [3], 2: [5]]).map(\.id), [1, 2])
        XCTAssertEqual(WindowFilter.resolving(records, located: [1, 2], minimized: [],
                                              spacesOf: [1: [3], 2: [3]]).map(\.id), [1])
    }

    func testOffScreenWindowOnNoSpaceIsAGhost() {
        let records = [makeRecord(1, onScreen: false), makeRecord(2, onScreen: false), makeRecord(3)]
        XCTAssertEqual(WindowFilter.resolving(records, located: [2], minimized: []).map(\.id), [2, 3],
                       "closed window 1 lingers on no space; on-screen 3 needs no space")
    }

    func testGhostTwinDoesNotReplaceTheRealWindow() {
        // A full-screen app reports its window twice; the first copy is on no space.
        let ghost = makeRecord(1, onScreen: false)
        let real = makeRecord(2, onScreen: false)
        XCTAssertEqual(WindowFilter.resolving([ghost, real], located: [2], minimized: []).map(\.id), [2])
    }

    func testMinimizedWindowsAndUnknownSpacesAreKept() {
        let records = [makeRecord(1, onScreen: false), makeRecord(2, title: "Other", onScreen: false)]
        XCTAssertEqual(WindowFilter.resolving(records, located: [], minimized: [1]).map(\.id), [1])
        XCTAssertEqual(WindowFilter.resolving(records, located: nil, minimized: []).map(\.id), [1, 2])
    }
}

final class SpaceDirectoryTests: XCTestCase {
    private func space(_ id: UInt64, fullScreen: Bool = false) -> [String: Any] {
        ["ManagedSpaceID": NSNumber(value: id), "type": NSNumber(value: fullScreen ? 4 : 0)]
    }

    func testNumbersDesktopsAndMarksFullScreen() {
        let displays: [[String: Any]] = [[
            "Current Space": space(3),
            "Spaces": [space(3), space(7), space(444, fullScreen: true)],
        ]]
        let result = SpaceDirectory.placements(
            displays: displays,
            activeSpace: 3,
            windowSpaces: [100: [3], 101: [7], 102: [444], 103: [999], 104: []]
        )
        XCTAssertEqual(result[100], .current)
        XCTAssertEqual(result[101], .desktop(2))
        XCTAssertEqual(result[102], .fullScreen)
        XCTAssertEqual(result[103], .current, "unknown spaces are not labelled")
        XCTAssertNil(result[104], "windows on no space are left out")
    }

    func testActiveFullScreenSpaceCountsAsCurrent() {
        let displays: [[String: Any]] = [["Spaces": [space(3), space(444, fullScreen: true)]]]
        let result = SpaceDirectory.placements(displays: displays, activeSpace: 444, windowSpaces: [1: [444], 2: [3]])
        XCTAssertEqual(result[1], .current)
        XCTAssertEqual(result[2], .desktop(1))
    }

    func testWindowOnAllDesktopsIsCurrent() {
        let displays: [[String: Any]] = [["Current Space": space(3), "Spaces": [space(3), space(7)]]]
        let result = SpaceDirectory.placements(displays: displays, activeSpace: 3, windowSpaces: [1: [7, 3], 2: [7]])
        XCTAssertEqual(result[1], .current)
        XCTAssertEqual(result[2], .desktop(2))
    }
}

final class DockOrderingTests: XCTestCase {
    private let chrome1 = window(1, "chrome")
    private let notes = window(2, "notes")
    private let chrome2 = window(3, "chrome")
    private let mail = window(4, "mail")

    func testGroupsByAppInFirstAppearanceOrder() {
        let result = DockOrdering.arrange([chrome1, notes, chrome2, mail], pinned: [], manualOrder: [])
        XCTAssertEqual(result.open.map(\.id), [1, 3, 2, 4])
    }

    func testPinnedAppsComeFirstInPinnedOrder() {
        let result = DockOrdering.arrange([chrome1, notes, chrome2, mail], pinned: ["mail", "notes"], manualOrder: [])
        XCTAssertEqual(result.open.map(\.id), [4, 2, 1, 3])
    }

    func testManualOrderWinsAndOthersFollow() {
        let result = DockOrdering.arrange([chrome1, notes, chrome2, mail], pinned: ["mail"], manualOrder: [3, 2])
        XCTAssertEqual(result.open.map(\.id), [3, 2, 4, 1])
    }

    func testMinimizedWindowsGetTheirOwnSection() {
        let result = DockOrdering.arrange([chrome1, window(5, "mail", minimized: true), notes], pinned: [], manualOrder: [])
        XCTAssertEqual(result.open.map(\.id), [1, 2])
        XCTAssertEqual(result.minimized.map(\.id), [5])
    }

    func testWindowsOfAnAppShareATile() {
        let minimized = window(5, "chrome", minimized: true), unknown = [window(6, ""), window(7, "")]
        let all = [notes, chrome2, mail, chrome1] + unknown + [minimized]
        XCTAssertEqual(DockOrdering.stacks(all, byApp: true).map { $0.windows.map(\.id) }, [[2], [3, 1, 5], [4], [6], [7]])
        XCTAssertEqual(DockOrdering.stacks(all, byApp: false).map { $0.windows.map(\.id) }, all.map { [$0.id] })
    }

    func testOneBadgePerApp() {
        XCTAssertEqual(DockOrdering.badgeCarriers([chrome1, notes, chrome2, mail]), [1, 2, 4])
    }
}

final class PanelLayoutTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1800, height: 1095)

    func testLeft() {
        let frames = PanelLayout.frames(edge: .left, thickness: 200, visibleFrame: visible, autoHide: false)
        XCTAssertEqual(frames.panel, CGRect(x: 0, y: 0, width: 200, height: 1095))
        XCTAssertEqual(frames.usable.minX, 200 + PanelLayout.windowGap)
        XCTAssertEqual(frames.usable.maxX, 1800)
    }

    func testRight() {
        let frames = PanelLayout.frames(edge: .right, thickness: 200, visibleFrame: visible, autoHide: false)
        XCTAssertEqual(frames.panel.minX, 1600)
        XCTAssertEqual(frames.usable.maxX, 1600 - PanelLayout.windowGap)
    }

    func testBottom() {
        let frames = PanelLayout.frames(edge: .bottom, thickness: 150, visibleFrame: visible, autoHide: false)
        XCTAssertEqual(frames.panel, CGRect(x: 0, y: 0, width: 1800, height: 150))
        XCTAssertEqual(frames.usable.minY, 150 + PanelLayout.windowGap)
    }

    func testTopSitsBelowTheMenuBar() {
        let frames = PanelLayout.frames(edge: .top, thickness: 150, visibleFrame: visible, autoHide: false)
        XCTAssertEqual(frames.panel, CGRect(x: 0, y: 945, width: 1800, height: 150))
        XCTAssertEqual(frames.usable.minY, 0)
        XCTAssertEqual(frames.usable.maxY, 945 - PanelLayout.windowGap)
        XCTAssertFalse(PanelEdge.top.isVertical)
    }

    func testTopRevealZoneIsBelowTheMenuBar() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1125)
        let zone = PanelLayout.revealZone(edge: .top, screenFrame: screen, visibleFrame: visible)
        XCTAssertEqual(zone.maxY, 1095)
        XCTAssertEqual(zone.height, PanelLayout.revealDepth)
    }

    func testTopPanelAlsoRevealsAtTheVeryTopAboveItself() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1125)
        let panel = CGRect(x: 700, y: 900, width: 400, height: 195)
        let zones = PanelLayout.revealZones(edge: .top, screenFrame: screen, visibleFrame: visible, panel: panel)
        XCTAssertEqual(zones.count, 2)
        XCTAssertTrue(zones.contains { $0.contains(CGPoint(x: 900, y: 1124)) }, "pointer stopped at the top")
        XCTAssertTrue(zones.contains { $0.contains(CGPoint(x: 900, y: 1125)) }, "topmost row reports y == maxY")
        XCTAssertTrue(zones.contains { $0.contains(CGPoint(x: 900, y: 1093)) }, "strip below the menu bar")
        XCTAssertFalse(zones.contains { $0.contains(CGPoint(x: 900, y: 1110) )}, "middle of the menu bar")
        XCTAssertFalse(zones.contains { $0.contains(CGPoint(x: 100, y: 1124)) }, "menus left of the panel")
    }

    func testOtherEdgesAndHiddenMenuBarHaveOneZone() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1125)
        XCTAssertEqual(PanelLayout.revealZones(edge: .left, screenFrame: screen, visibleFrame: visible).count, 1)
        XCTAssertEqual(PanelLayout.revealZones(edge: .top, screenFrame: screen, visibleFrame: screen).count, 1)
        let noMenuBar = PanelLayout.revealZones(edge: .top, screenFrame: screen, visibleFrame: screen)
        XCTAssertTrue(noMenuBar[0].contains(CGPoint(x: 900, y: 1125)))
    }

    func testAutoHideReservesNothing() {
        let frames = PanelLayout.frames(edge: .left, thickness: 200, visibleFrame: visible, autoHide: true)
        XCTAssertEqual(frames.reserved, .zero)
        XCTAssertEqual(frames.usable, visible)
    }

    func testRevealZoneHugsTheEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1125)
        XCTAssertEqual(PanelLayout.revealZone(edge: .right, screenFrame: screen).minX, 1800 - PanelLayout.revealDepth)
        XCTAssertEqual(PanelLayout.revealZone(edge: .bottom, screenFrame: screen).height, PanelLayout.revealDepth)
    }

    func testPanelIsOnlyAsLongAsItsTilesCentredOnTheEdge() {
        let frames = PanelLayout.frames(edge: .left, thickness: 200, visibleFrame: visible, autoHide: true,
                                        contentLength: 300)
        let length = 300 + 2 * PanelLayout.endInset
        XCTAssertEqual(frames.panel.height, length)
        XCTAssertEqual(frames.panel.midY, visible.midY, accuracy: 1)
        XCTAssertEqual(frames.panel.width, 200)

        let bottom = PanelLayout.frames(edge: .bottom, thickness: 150, visibleFrame: visible, autoHide: true,
                                        contentLength: 600)
        XCTAssertEqual(bottom.panel.width, 600 + 2 * PanelLayout.endInset)
        XCTAssertEqual(bottom.panel.midX, visible.midX, accuracy: 1)
        XCTAssertEqual(bottom.panel.minY, 0)
    }

    func testLongContentIsClampedToTheEdge() {
        let frames = PanelLayout.frames(edge: .bottom, thickness: 150, visibleFrame: visible, autoHide: true,
                                        contentLength: 5000)
        XCTAssertEqual(frames.panel, CGRect(x: 0, y: 0, width: 1800, height: 150))
    }

    func testWindowsStayClearOfTheWholeEdgeWhateverTheTilesLength() {
        let frames = PanelLayout.frames(edge: .left, thickness: 200, visibleFrame: visible, autoHide: false,
                                        contentLength: 300)
        XCTAssertLessThan(frames.panel.height, visible.height)
        XCTAssertEqual(frames.reserved.height, visible.height)
        XCTAssertEqual(frames.usable.minX, 200 + PanelLayout.windowGap)
    }

    func testRevealZoneCoversOnlyThePanelsStretch() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1125)
        let panel = CGRect(x: 0, y: 400, width: 200, height: 300)
        let zone = PanelLayout.revealZone(edge: .left, screenFrame: screen, panel: panel)
        XCTAssertEqual(zone, CGRect(x: 0, y: 400, width: PanelLayout.revealDepth, height: 300))
        XCTAssertFalse(zone.contains(CGPoint(x: 1, y: 100)))
        XCTAssertTrue(zone.contains(CGPoint(x: 3, y: 500)))
    }

    func testRevealedPanelStaysAtLeastTheMinimumThenHidesAfterTheDelay() {
        let revealed = Date(timeIntervalSinceReferenceDate: 0)
        // Pointer leaves right away: the minimum wins.
        XCTAssertEqual(PanelLayout.hideDeadline(revealedAt: revealed, leftAt: revealed.addingTimeInterval(0.5),
                                                minimumVisible: 2, delay: 0.4),
                       revealed.addingTimeInterval(2))
        // Pointer leaves after the minimum: the usual delay applies.
        XCTAssertEqual(PanelLayout.hideDeadline(revealedAt: revealed, leftAt: revealed.addingTimeInterval(5),
                                                minimumVisible: 2, delay: 0.4),
                       revealed.addingTimeInterval(5.4))
    }
}

final class PanelMetricsTests: XCTestCase {
    func testSizeSliderRangeAndClamping() {
        XCTAssertEqual(PanelMetrics(size: 0).tileWidth, 120)
        XCTAssertEqual(PanelMetrics(size: 1).tileWidth, 360)
        XCTAssertEqual(PanelMetrics(size: -5), PanelMetrics(size: 0))
        XCTAssertEqual(PanelMetrics(size: 5), PanelMetrics(size: 1))
    }

    func testThicknessIncludesInsets() {
        let metrics = PanelMetrics(size: 0)
        let ends = PanelMetrics.edgeGap + PanelMetrics.edgeInset
        XCTAssertEqual(metrics.thickness(for: .top), metrics.tileHeight + 5 + metrics.captionHeight + ends)
        XCTAssertEqual(metrics.thickness(for: .left), metrics.tileWidth + 10 + ends)
        XCTAssertEqual(metrics.thickness(for: .left, background: true), metrics.tileWidth + 10 + ends + PanelMetrics.edgeInset)
    }

    func testEdgeGapIsMinimal() {
        XCTAssertEqual(PanelMetrics.edgeSideInset(), 4, "like the Dock")
    }

    /// No state may need more depth than the panel has, or the tile would be cut off.
    func testEveryTileFitsThePanelDepth() {
        for small in [false, true] {
            for step in 0...10 {
                let metrics = PanelMetrics(size: Double(step) / 10, small: small)
                for edge in PanelEdge.allCases {
                    let room = metrics.thickness(for: edge) - PanelMetrics.edgeGap - PanelMetrics.edgeInset
                    for minimized in [false, true] {
                        let plate = metrics.plateSize(imageSize: CGSize(width: 900, height: 700), edge: edge, isMinimized: minimized)
                        XCTAssertEqual(edge.isVertical ? plate.width : plate.height, room, "\(edge) \(small) \(minimized)")
                    }
                }
            }
        }
    }

    func testBorrowedWindowComesBesideThePanel() {
        let size = CGSize(width: 800, height: 600)
        func beside(_ edge: PanelEdge, _ size: CGSize, _ x: CGFloat, _ y: CGFloat) -> CGRect {
            let room = PanelLayout.frames(edge: edge, thickness: 200, visibleFrame: Self.area, autoHide: false).usable
            let frame = PanelLayout.beside(room: room, size: size, pointer: CGPoint(x: x, y: y), edge: edge)
            XCTAssertTrue(room.contains(frame), "\(edge)")
            return frame
        }
        XCTAssertEqual(beside(.left, size, 100, 565), CGRect(x: 212, y: 265, width: 800, height: 600))
        XCTAssertEqual(beside(.left, size, 100, 10).minY, 0, "stays on the screen")
        XCTAssertEqual(beside(.left, CGSize(width: 1590, height: 900), 100, 10).minX, 210, "a small gap when there is no room for more")
        XCTAssertEqual(beside(.left, CGSize(width: 1790, height: 1130), 100, 10), CGRect(x: 204, y: 0, width: 1596, height: 1130))
        XCTAssertEqual(beside(.right, size, 1700, 565).maxX, 1588)
        XCTAssertEqual(beside(.right, CGSize(width: 1790, height: 1130), 1700, 565).maxX, 1596)
        XCTAssertEqual(beside(.bottom, size, 1790, 50).origin, CGPoint(x: 1000, y: 212))
        XCTAssertEqual(beside(.top, size, 10, 1100).origin, CGPoint(x: 0, y: 318))
    }

    private static let area = CGRect(x: 0, y: 0, width: 1800, height: 1130)

    private func cleared(_ frame: CGRect, _ edge: PanelEdge = .left, last: CGRect? = nil, thicknessBefore: CGFloat? = nil) -> CGRect {
        func room(_ thickness: CGFloat) -> CGRect {
            PanelLayout.frames(edge: edge, thickness: thickness, visibleFrame: Self.area, autoHide: false).usable
        }
        return PanelLayout.cleared(frame, room: room(196), edge: edge, visibleFrame: Self.area, last: last, lastRoom: thicknessBefore.map(room))
    }

    func testMovedWindowShiftsOutOfThePanel() {
        let free = CGRect(x: 200, y: 100, width: 700, height: 500)
        XCTAssertEqual(cleared(free), free)
        XCTAssertEqual(cleared(free.offsetBy(dx: -150, dy: 40), last: free), free.offsetBy(dx: 0, dy: 40), "keeps its size")
        XCTAssertEqual(cleared(free.offsetBy(dx: -400, dy: 0)), free, "also when it hangs off the screen")
        XCTAssertEqual(cleared(CGRect(x: 100, y: 0, width: 1750, height: 900)), CGRect(x: 200, y: 0, width: 1600, height: 900))
        for edge in PanelEdge.allCases {
            let room = PanelLayout.frames(edge: edge, thickness: 196, visibleFrame: Self.area, autoHide: false).usable
            for frame in [Self.area, CGRect(x: 0, y: 0, width: 900, height: 565), CGRect(x: 900, y: 565, width: 900, height: 565)] {
                let result = cleared(frame, edge)
                XCTAssertTrue(room.contains(result), "\(edge) \(frame)")
                XCTAssertEqual(cleared(result, edge), result, "settled")
            }
        }
    }

    func testSidePulledUnderThePanelComesBackAlone() {
        let before = CGRect(x: 300, y: 100, width: 700, height: 500)
        XCTAssertEqual(cleared(CGRect(x: 90, y: 100, width: 910, height: 500), last: before), CGRect(x: 200, y: 100, width: 800, height: 500))
        XCTAssertEqual(cleared(CGRect(x: 0, y: 0, width: 900, height: 1130)), CGRect(x: 200, y: 0, width: 700, height: 1130), "tiled by macOS")
        XCTAssertEqual(cleared(CGRect(x: 0, y: 0, width: 300, height: 1130)), CGRect(x: 200, y: 0, width: 300, height: 1130), "too little would be left")
    }

    func testWindowThatSpansTheScreenFollowsThePanel() {
        let full = CGRect(x: 200, y: 0, width: 1600, height: 1130), half = CGRect(x: 200, y: 0, width: 700, height: 1130)
        XCTAssertEqual(cleared(CGRect(x: 304, y: 0, width: 1496, height: 1130), thicknessBefore: 300), full, "thinner panel")
        XCTAssertEqual(cleared(CGRect(x: 104, y: 0, width: 796, height: 1130), thicknessBefore: 100), half, "thicker panel")
        let floating = CGRect(x: 304, y: 200, width: 700, height: 500)
        XCTAssertEqual(cleared(floating, thicknessBefore: 300), floating)
    }

    func testSmallTilesTakeLessRoom() {
        let (full, small) = (PanelMetrics(size: 0.4), PanelMetrics(size: 0.4, small: true))
        for edge in PanelEdge.allCases { XCTAssertLessThan(small.thickness(for: edge), full.thickness(for: edge)) }
    }

    func testTileKeepsAspectRatioWithinBounds() {
        let metrics = PanelMetrics(size: 0.5)
        let wide = metrics.tileSize(imageSize: CGSize(width: 1600, height: 900), edge: .left)
        XCTAssertEqual(wide.width, metrics.tileWidth)
        XCTAssertEqual(wide.height, (metrics.tileWidth * 900 / 1600).rounded())
        let veryTall = metrics.tileSize(imageSize: CGSize(width: 100, height: 1000), edge: .left)
        XCTAssertEqual(veryTall.height, (metrics.tileWidth * 1.1).rounded(), "clamped")
        let bottom = metrics.tileSize(imageSize: CGSize(width: 1600, height: 900), edge: .bottom)
        XCTAssertEqual(bottom.height, metrics.tileHeight)
    }
}

final class CaptureGeometryTests: XCTestCase {
    func testFittedSizeKeepsAspectAndNeverUpscales() {
        XCTAssertEqual(WindowCapturer.fittedSize(for: CGSize(width: 1800, height: 1000), within: CGSize(width: 480, height: 320)),
                       CGSize(width: 480, height: 267))
        XCTAssertEqual(WindowCapturer.fittedSize(for: CGSize(width: 200, height: 100), within: CGSize(width: 480, height: 320)),
                       CGSize(width: 200, height: 100))
    }

    func testFingerprintIsStableAndSensitive() throws {
        func solid(_ gray: CGFloat) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            return try XCTUnwrap(context.makeImage())
        }
        XCTAssertEqual(ImageFingerprint.of(try solid(0.2)), ImageFingerprint.of(try solid(0.2)))
        XCTAssertNotEqual(ImageFingerprint.of(try solid(0.2)), ImageFingerprint.of(try solid(0.8)))
    }

    func testFingerprintSeesAShortNewLineOfText() throws {
        // A thumbnail-sized dark window; the mark is about one short chat message.
        func window(mark: CGRect?) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 480, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(gray: 0.15, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 300))
            context.setFillColor(gray: 0.45, alpha: 1)
            if let mark { context.fill(mark) }
            return try XCTUnwrap(context.makeImage())
        }
        let empty = ImageFingerprint.of(try window(mark: nil))
        for x in stride(from: 10, through: 430, by: 35) {
            for y in stride(from: 10, through: 280, by: 27) {
                XCTAssertNotEqual(empty, ImageFingerprint.of(try window(mark: CGRect(x: x, y: y, width: 30, height: 4))),
                                  "missed at \(x), \(y)")
            }
        }
    }

    func testCaptureCadenceFollowsChangesAndSlowsDownWhenStill() {
        XCTAssertEqual(CaptureCadence.next(after: nil, changed: false), CaptureCadence.fastest)
        var interval = CaptureCadence.next(after: 4, changed: true)
        XCTAssertEqual(interval, CaptureCadence.fastest)
        var seen: [TimeInterval] = []
        for _ in 0..<5 {
            interval = CaptureCadence.next(after: interval, changed: false)
            seen.append(interval)
        }
        XCTAssertEqual(seen, [2, 4, 4, 4, 4])
    }
}

final class AttentionTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    /// Changes every second for `busy` seconds, then stays the same for `still`.
    private func run(busy: Int, still: Int, ignored: Bool = false) -> Attention {
        var attention = Attention()
        for second in 0...busy {
            attention.captured(1, changed: true, ignored: ignored, at: start.addingTimeInterval(Double(second)))
        }
        for second in stride(from: busy + 1, through: busy + still, by: 1) {
            attention.captured(1, changed: false, ignored: ignored, at: start.addingTimeInterval(Double(second)))
        }
        return attention
    }

    func testBusyWindowCallsOnceItComesToRest() {
        XCTAssertEqual(run(busy: 20, still: 29).calls.windows, [], "an assistant that thinks is not at the end")
        XCTAssertEqual(run(busy: 20, still: 30).calls.windows, [1])
        XCTAssertEqual(run(busy: 5, still: 60).calls.windows, [], "too short to matter")
        XCTAssertEqual(run(busy: 20, still: 60, ignored: true).calls.windows, [], "in use or playing")
    }

    func testWorkThatGoesOnTakesTheCallBackAndTheNextOneWaits() {
        func at(_ second: Int) -> Date { start.addingTimeInterval(Double(second)) }
        var attention = run(busy: 20, still: 30)
        attention.captured(1, changed: true, ignored: false, at: at(60))
        XCTAssertEqual(attention.calls.windows, [1], "one change is no work")
        for second in 61...80 { attention.captured(1, changed: true, ignored: false, at: at(second)) }
        XCTAssertEqual(attention.calls.windows, [], "it was a false one")
        // It called at 50, so not before 650, however often it rests until then.
        for second in 81...649 { attention.captured(1, changed: false, ignored: false, at: at(second)) }
        XCTAssertEqual(attention.calls.windows, [])
        attention.captured(1, changed: false, ignored: false, at: at(650))
        XCTAssertEqual(attention.calls.windows, [1], "late, not lost")
    }

    func testAClockIsNoWork() {
        var attention = Attention()
        for second in 0...300 {
            attention.captured(1, changed: second % 20 == 0 && second < 200, ignored: false, at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertEqual(attention.calls.windows, [])
    }

    private func placed(_ id: WindowNumber, _ bounds: CGRect, isOnScreen: Bool = true) -> DockWindow {
        DockWindow(id: id, pid: 1, bundleID: "a", appName: "a", title: "", bounds: bounds,
                   isOnScreen: isOnScreen, isMinimized: false)
    }

    func testOutOfSightMeansFullyCoveredOrOffScreen() {
        let left = placed(1, CGRect(x: 0, y: 0, width: 500, height: 800))
        let right = placed(2, CGRect(x: 500, y: 0, width: 500, height: 800))
        let behind = placed(3, CGRect(x: 100, y: 100, width: 800, height: 600))
        let elsewhere = placed(4, .zero, isOnScreen: false)
        XCTAssertEqual(Attention.outOfSight([left, right, behind, elsewhere]), [3, 4], "two windows cover it together")
        XCTAssertEqual(Attention.outOfSight([left, behind, right]), [], "partly covered")
    }

    func testCoveringABusyWindowIsNoCall() {
        let window = placed(1, CGRect(x: 0, y: 0, width: 500, height: 500))
        let cover = placed(2, CGRect(x: 0, y: 0, width: 900, height: 900))
        var attention = run(busy: 20, still: 0)
        attention.arranged([window, cover])
        attention.arranged([cover, window])
        attention.captured(1, changed: false, ignored: false, at: start.addingTimeInterval(40))
        XCTAssertEqual(attention.calls.windows, [], "it only stopped drawing")
        for second in 41...60 { attention.captured(1, changed: true, ignored: false, at: start.addingTimeInterval(Double(second))) }
        attention.arranged([cover, window])
        attention.captured(1, changed: false, ignored: false, at: start.addingTimeInterval(90))
        XCTAssertEqual(attention.calls.windows, [1], "kept drawing behind the other window")
    }

    func testOpeningOrClosingEndsTheCall() {
        var opened = run(busy: 20, still: 30)
        opened.opened(1, app: "a")
        XCTAssertEqual(opened.calls, Attention.Calls())
        var closed = run(busy: 20, still: 30)
        closed.closed(1)
        XCTAssertEqual(closed.calls, Attention.Calls())
    }

    func testOnlyARisingBadgeOfAnotherAppCalls() {
        func calls(_ old: [String: String], _ new: [String: String], front: String? = nil) -> Set<String> {
            var attention = Attention()
            attention.badgesChanged(from: old, to: new, front: front)
            return attention.calls.apps
        }
        XCTAssertEqual(calls([:], ["mail": "1"]), ["mail"])
        XCTAssertEqual(calls(["mail": "9"], ["mail": "10"]), ["mail"])
        XCTAssertEqual(calls(["mail": "3"], ["mail": "2"]), [])
        XCTAssertEqual(calls(["chat": "•"], ["chat": "•"]), [])
        XCTAssertEqual(calls([:], ["mail": "1"], front: "mail"), [])
    }

    func testReadingElsewhereEndsTheCall() {
        var attention = Attention()
        attention.badgesChanged(from: [:], to: ["mail": "1"], front: nil)
        attention.badgesChanged(from: ["mail": "1"], to: [:], front: nil)
        XCTAssertEqual(attention.calls.apps, [])
    }
}

final class FollowingTests: XCTestCase {
    private func at(_ second: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(second)) }

    /// Follows window 1, which changes every second for `busy` seconds, then stays the same for `still`.
    private func run(busy: Int, still: Int, inUse: Bool = false) -> Following {
        var following = Following()
        following.follow(1, at: at(0))
        for second in 1..<(busy + still + 1) {
            following.captured(1, changed: second <= busy, inUse: inUse, at: at(second))
        }
        return following
    }

    func testGoesQuietAfterWork() {
        XCTAssertNil(run(busy: 5, still: 29).windows[1]?.quietSince, "a build has silent steps")
        XCTAssertEqual(run(busy: 5, still: 30).windows[1]?.quietSince, at(5), "short work counts too")
        XCTAssertNil(run(busy: 1, still: 60).windows[1]?.quietSince, "one change is no work")
        XCTAssertNil(run(busy: 0, still: 60).windows[1]?.quietSince, "nothing happened yet")
        XCTAssertNil(run(busy: 5, still: 60, inUse: true).windows[1]?.quietSince, "the user sees it")
    }

    func testWorkThatGoesOnTakesTheCallBack() {
        var following = run(busy: 5, still: 30)
        following.captured(1, changed: true, inUse: false, at: at(40))
        XCTAssertNotNil(following.windows[1]?.quietSince, "a clock")
        following.captured(1, changed: true, inUse: false, at: at(41))
        XCTAssertEqual(following.windows[1], Follow(start: at(0)))
    }

    func testRareChangesDoNotAddUpToWork() {
        var following = Following()
        following.follow(1, at: at(0))
        for second in 1...300 { following.captured(1, changed: second % 60 == 0, inUse: false, at: at(second)) }
        XCTAssertNil(following.windows[1]?.quietSince)
    }

    func testOpeningEndsOnlyAQuietFollow() {
        var quiet = run(busy: 5, still: 30)
        quiet.opened(1)
        XCTAssertEqual(quiet.windows, [:])
        var working = run(busy: 5, still: 0)
        working.opened(1)
        XCTAssertNotNil(working.windows[1])
    }

    func testCoveringAWorkingWindowIsNotQuiet() {
        func placed(_ id: WindowNumber) -> DockWindow {
            DockWindow(id: id, pid: 1, bundleID: "a", appName: "a", title: "",
                       bounds: CGRect(x: 0, y: 0, width: 500, height: 500), isOnScreen: true, isMinimized: false)
        }
        func covered(after still: Int) -> Date? {
            var following = run(busy: 5, still: still)
            following.arranged([placed(1), placed(2)], at: at(5 + still))
            following.arranged([placed(2), placed(1)], at: at(5 + still))
            following.captured(1, changed: false, inUse: false, at: at(60))
            return following.windows[1]?.quietSince
        }
        XCTAssertNil(covered(after: 2), "it may only have stopped drawing")
        XCTAssertEqual(covered(after: 15), at(5), "it was still before that")
    }

    func testOtherWindowsAreLeftAlone() {
        var following = Following()
        for second in 0...60 { following.captured(2, changed: second < 9, inUse: false, at: at(second)) }
        XCTAssertEqual(following.windows, [:])
    }
}

final class LayoutMemoryTests: XCTestCase {
    func testLabelAppliesOnlyToTheSameApp() {
        var memory = LayoutMemory()
        memory.setLabel("Work", for: window(7, "chrome"))
        XCTAssertEqual(memory.label(for: window(7, "chrome")), "Work")
        XCTAssertNil(memory.label(for: window(7, "mail")), "reused window number, different app")
        memory.setLabel("  ", for: window(7, "chrome"))
        XCTAssertNil(memory.label(for: window(7, "chrome")), "blank label clears it")
    }

    func testMoveAndForget() {
        var memory = LayoutMemory()
        memory.move(3, before: 1, currentOrder: [1, 2, 3])
        XCTAssertEqual(memory.manualOrder, [3, 1, 2])
        memory.move(3, before: nil, currentOrder: memory.manualOrder)
        XCTAssertEqual(memory.manualOrder, [1, 2, 3])
        memory.forget([2])
        XCTAssertEqual(memory.manualOrder, [1, 3])
    }

    func testReorderingOnePanelKeepsAnotherPanelsOrder() {
        var memory = LayoutMemory()
        memory.move(2, before: 1, currentOrder: [1, 2])      // display A shows 1 and 2
        memory.move(4, before: 3, currentOrder: [3, 4])      // display B shows 3 and 4
        XCTAssertEqual(memory.manualOrder, [4, 3, 2, 1])
    }

    func testRoundTripAndFutureVersionIgnored() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "DocklaneTests-\(UUID().uuidString)"))
        var memory = LayoutMemory()
        memory.setLabel("Notes", for: window(9, "notes"))
        memory.move(9, before: nil, currentOrder: [4])
        memory.save(to: defaults, key: "layout")
        let loaded = LayoutMemory.load(from: defaults, key: "layout")
        XCTAssertEqual(loaded.manualOrder, memory.manualOrder)
        XCTAssertEqual(loaded.labels, memory.labels)

        var future = memory
        future.version = LayoutMemory.currentVersion + 1
        future.save(to: defaults, key: "layout")
        let fresh = LayoutMemory.load(from: defaults, key: "layout")
        XCTAssertTrue(fresh.manualOrder.isEmpty && fresh.labels.isEmpty, "unknown format → start fresh")
    }
}

final class WindowPlacementTests: XCTestCase {
    private let area = CGRect(x: 100, y: 0, width: 1600, height: 1000)

    func testHalves() {
        let current = CGRect(x: 300, y: 300, width: 800, height: 600)
        XCTAssertEqual(PlacementPreset.leftHalf.frame(in: area, current: current), CGRect(x: 100, y: 0, width: 800, height: 1000))
        XCTAssertEqual(PlacementPreset.rightHalf.frame(in: area, current: current), CGRect(x: 900, y: 0, width: 800, height: 1000))
        XCTAssertEqual(PlacementPreset.topHalf.frame(in: area, current: current), CGRect(x: 100, y: 500, width: 1600, height: 500))
        XCTAssertEqual(PlacementPreset.bottomHalf.frame(in: area, current: current), CGRect(x: 100, y: 0, width: 1600, height: 500))
        XCTAssertEqual(PlacementPreset.fill.frame(in: area, current: current), area)
    }

    func testCenterKeepsSizeWhenItFits() {
        let centered = PlacementPreset.center.frame(in: area, current: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertEqual(centered, CGRect(x: 500, y: 200, width: 800, height: 600))
        let tooBig = PlacementPreset.center.frame(in: area, current: CGRect(x: 0, y: 0, width: 3000, height: 2000))
        XCTAssertEqual(tooBig.size, CGSize(width: 1120, height: 700))
    }
}

final class WorkspaceTests: XCTestCase {
    private func live(_ id: WindowNumber, _ bundleID: String, _ title: String) -> DockWindow {
        DockWindow(id: id, pid: 1, bundleID: bundleID, appName: bundleID, title: title,
                   bounds: .zero, isOnScreen: true)
    }

    private func saved(_ bundleID: String, _ title: String) -> SavedWindow {
        SavedWindow(bundleID: bundleID, appName: bundleID, title: title, frame: .zero)
    }

    func testExactTitlesFirstThenRemainingWindowsOfTheApp() {
        let pairs = WorkspaceMatcher.match(
            saved: [saved("chrome", "Mail"), saved("chrome", "Docs"), saved("notes", "Ideas")],
            live: [live(1, "chrome", "Docs"), live(2, "chrome", "News"), live(3, "notes", "Other")]
        )
        let mapping = Dictionary(uniqueKeysWithValues: pairs.map { ($0.saved.title, $0.window.id) })
        XCTAssertEqual(mapping["Docs"], 1, "exact title")
        XCTAssertEqual(mapping["Mail"], 2, "leftover chrome window")
        XCTAssertEqual(mapping["Ideas"], 3, "only notes window")
    }

    func testEachLiveWindowUsedOnceAndMissingAppsSkipped() {
        let pairs = WorkspaceMatcher.match(saved: [saved("chrome", "A"), saved("chrome", "B"), saved("mail", "C")],
                                           live: [live(1, "chrome", "X")])
        XCTAssertEqual(pairs.count, 1)
    }

    func testProfileListsAppsOnce() {
        let profile = WorkspaceProfile(name: "Work", windows: [saved("a", "1"), saved("b", "2"), saved("a", "3")])
        XCTAssertEqual(profile.bundleIDs, ["a", "b"])
    }

    func testLibraryRoundTrip() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "DocklaneTests-\(UUID().uuidString)"))
        var library = WorkspaceLibrary()
        library.profiles = [WorkspaceProfile(name: "Study", windows: [saved("notes", "N")])]
        library.save(to: defaults, key: "ws")
        XCTAssertEqual(WorkspaceLibrary.load(from: defaults, key: "ws"), library)
    }
}

final class AudioAndSearchTests: XCTestCase {
    func testHelperProcessCountsForItsApp() {
        let playing: Set<String> = ["com.google.Chrome.helper", "com.spotify.client"]
        XCTAssertTrue(AudioActivity.isPlaying("com.google.Chrome", in: playing))
        XCTAssertTrue(AudioActivity.isPlaying("com.spotify.client", in: playing))
        XCTAssertFalse(AudioActivity.isPlaying("com.google.Chrome.canary", in: ["com.google.Chrome"]))
        XCTAssertFalse(AudioActivity.isPlaying("", in: playing))
    }

    func testSearchIgnoresCaseDiacriticsAndWordOrder() {
        let window = DockWindow(id: 1, pid: 1, bundleID: "chrome", appName: "Google Chrome",
                                title: "ÇALIŞMA_REHBERİ notes", bounds: .zero, isOnScreen: true)
        XCTAssertTrue(WindowSearch.matches(window, label: nil, query: "calisma"))
        XCTAssertTrue(WindowSearch.matches(window, label: nil, query: "rehberi chrome"))
        XCTAssertTrue(WindowSearch.matches(window, label: "Tez", query: "tez"))
        XCTAssertFalse(WindowSearch.matches(window, label: nil, query: "netflix"))
        XCTAssertTrue(WindowSearch.matches(window, label: nil, query: "  "))
    }
}

final class LanguageCodeTests: XCTestCase {
    let available = ["en", "tr", "zh-Hans", "pt", "ar"]

    func testExactAndRegionalCodesMatch() {
        XCTAssertEqual(LanguageCode.match("tr", in: available), "tr")
        XCTAssertEqual(LanguageCode.match("pt-BR", in: available), "pt")
        XCTAssertEqual(LanguageCode.match("zh-Hans-CN", in: available), "zh-Hans")
        XCTAssertEqual(LanguageCode.match("en-GB", in: available), "en")
    }

    func testDifferentScriptsAndPrefixLookalikesDoNotMatch() {
        XCTAssertNil(LanguageCode.match("zh-Hant", in: available))
        XCTAssertNil(LanguageCode.match("ta", in: available))
        XCTAssertNil(LanguageCode.match("arn", in: available))
    }
}

/// Every string in the catalog is translated into every language, with the same placeholders.
final class LocalizationCatalogTests: XCTestCase {
    static let languages = ["ar", "bn", "es", "fr", "hi", "id", "pt", "ru", "tr", "zh-Hans"]

    func testEveryStringIsTranslatedWithMatchingPlaceholders() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Localization/Localizable.xcstrings")
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
        XCTAssertFalse(strings.isEmpty)

        func placeholders(_ text: String) -> [String] {
            text.matches(of: /%(lld|@)/).map { String($0.output.0) }.sorted()
        }
        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
            for language in Self.languages {
                let localization = localizations[language]
                let unit = localization?["stringUnit"] as? [String: String]
                var value = try XCTUnwrap(unit?["value"], "\(key) has no \(language) translation")
                // Plural substitutions: "%#@windows@" stands for its argument's format specifier.
                let substitutions = localization?["substitutions"] as? [String: [String: Any]] ?? [:]
                for (name, substitution) in substitutions {
                    let specifier = try XCTUnwrap(substitution["formatSpecifier"] as? String)
                    value = value.replacingOccurrences(of: "%#@\(name)@", with: "%" + specifier)
                }
                XCTAssertFalse(value.isEmpty, "\(key) is empty in \(language)")
                XCTAssertEqual(placeholders(value), placeholders(key), "\(key) placeholders differ in \(language)")
            }
        }
    }
}

final class HintTextTests: XCTestCase {
    func testItemsStayTogetherAndBreaksFallAfterTheDot() {
        let text = HintText.wrappingBetweenItems("Tab next  ·  / search  ·  Esc cancel")
        XCTAssertEqual(text, "Tab\u{00A0}next\u{00A0}·  /\u{00A0}search\u{00A0}·  Esc\u{00A0}cancel")
        // The only ordinary spaces are the break points after each dot.
        XCTAssertEqual(text.components(separatedBy: " ").filter { !$0.isEmpty }.count, 3)
    }

    func testTextWithoutSeparatorsIsOneUnbreakableItem() {
        XCTAssertEqual(HintText.wrappingBetweenItems("Return switch"), "Return\u{00A0}switch")
    }
}

final class SwitcherStartTests: XCTestCase {
    private func win(_ id: WindowNumber, pid: pid_t, minimized: Bool = false) -> DockWindow {
        DockWindow(id: id, pid: pid, bundleID: "app\(pid)", appName: "App \(pid)", title: "",
                   bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
                   isOnScreen: !minimized, isMinimized: minimized)
    }

    func testFirstPressSelectsTheNextApp() {
        let items = [win(1, pid: 10), win(2, pid: 20), win(3, pid: 30)]
        let result = SwitcherStart.arrange(items, current: 1, frontPID: 10, reverse: false)
        XCTAssertEqual(result.items.map(\.id), [1, 2, 3])
        XCTAssertEqual(result.selection, 1)
    }

    func testStaleRecentListStillStartsFromTheFocusedWindow() {
        // The focused window (3) was not yet recorded as most recent.
        let items = [win(1, pid: 10), win(2, pid: 20), win(3, pid: 30)]
        let result = SwitcherStart.arrange(items, current: 3, frontPID: 30, reverse: false)
        XCTAssertEqual(result.items.map(\.id), [3, 1, 2])
        XCTAssertEqual(result.items[result.selection].id, 1)
    }

    func testOtherWindowsOfTheSameAppAreSkippedOnFirstPress() {
        let items = [win(1, pid: 10), win(2, pid: 10), win(3, pid: 30)]
        let result = SwitcherStart.arrange(items, current: 1, frontPID: 10, reverse: false)
        XCTAssertEqual(result.items[result.selection].id, 3)
    }

    func testSingleAppFallsBackToItsNextWindow() {
        let items = [win(1, pid: 10), win(2, pid: 10)]
        XCTAssertEqual(SwitcherStart.arrange(items, current: 1, frontPID: 10, reverse: false).selection, 1)
    }

    func testMinimizedWindowsOfOtherAppsAreNotTheFirstTarget() {
        let items = [win(1, pid: 10), win(2, pid: 10), win(3, pid: 30, minimized: true)]
        XCTAssertEqual(SwitcherStart.arrange(items, current: 1, frontPID: 10, reverse: false).selection, 1)
    }

    func testNothingFocusedSelectsTheFirstWindow() {
        // Desktop or an app without windows is in front: the first window is the target.
        let items = [win(1, pid: 10), win(2, pid: 20)]
        XCTAssertEqual(SwitcherStart.arrange(items, current: nil, frontPID: 99, reverse: false).selection, 0)
        XCTAssertEqual(SwitcherStart.arrange(items, current: nil, frontPID: nil, reverse: false).selection, 0)
    }

    func testFrontAppWithoutFocusedWindowStillCountsAsHere() {
        let items = [win(1, pid: 10), win(2, pid: 20)]
        XCTAssertEqual(SwitcherStart.arrange(items, current: nil, frontPID: 10, reverse: false).selection, 1)
    }

    func testReverseSelectsTheLastItem() {
        let items = [win(1, pid: 10), win(2, pid: 20), win(3, pid: 30)]
        XCTAssertEqual(SwitcherStart.arrange(items, current: 1, frontPID: 10, reverse: true).selection, 2)
        XCTAssertEqual(SwitcherStart.arrange([win(1, pid: 10)], current: 1, frontPID: 10, reverse: false).selection, 0)
    }
}

final class ThumbnailSizeTests: XCTestCase {
    private let card = CGSize(width: 216, height: 135)

    func testTypicalWindowIsCapturedAtTileSizeNotMore() {
        let metrics = PanelMetrics(size: 0.4)  // tiles 216 pt wide
        let size = metrics.thumbnailPixelSize(for: CGSize(width: 1400, height: 1000), edge: .left,
                                              scale: 1, otherImage: card)
        XCTAssertEqual(size, CGSize(width: 216, height: 155))
    }

    func testSmallTilesStillFillTheSwitcherCard() {
        let metrics = PanelMetrics(size: 0)  // tiles 120 pt wide
        let size = metrics.thumbnailPixelSize(for: CGSize(width: 1600, height: 1000), edge: .left,
                                              scale: 1, otherImage: card)
        XCTAssertEqual(size, CGSize(width: 216, height: 135))
    }

    func testRetinaDoublesThePixels() {
        let metrics = PanelMetrics(size: 0.4)
        let size = metrics.thumbnailPixelSize(for: CGSize(width: 1400, height: 1000), edge: .left,
                                              scale: 2, otherImage: card)
        XCTAssertEqual(size, CGSize(width: 432, height: 309))
    }

    func testEveryTileAndCardIsCoveredForAnyShape() {
        for step in 0...10 {
            let metrics = PanelMetrics(size: Double(step) / 10)
            for edge in PanelEdge.allCases {
                for ratio in [0.15, 0.4, 0.6, 1.0, 1.1, 2.5] {
                    let source = CGSize(width: 3000, height: 3000 * ratio)
                    let pixels = metrics.thumbnailPixelSize(for: source, edge: edge, scale: 1, otherImage: card)
                    let tile = metrics.tileSize(imageSize: source, edge: edge)
                    XCTAssertGreaterThanOrEqual(pixels.width, tile.width, "\(edge) \(step) \(ratio)")
                    XCTAssertGreaterThanOrEqual(pixels.height, tile.height, "\(edge) \(step) \(ratio)")
                    XCTAssertGreaterThanOrEqual(pixels.width, card.width, "\(edge) \(step) \(ratio)")
                    XCTAssertGreaterThanOrEqual(pixels.height, card.height, "\(edge) \(step) \(ratio)")
                }
            }
        }
    }
}

final class SwitcherKeysTests: XCTestCase {
    private func press(_ special: SwitcherKeyPress.Special? = nil, _ character: String? = nil,
                       base: String? = nil, text: String? = nil, held: Bool = true,
                       shift: Bool = false, other: Bool = false) -> SwitcherKeyPress {
        SwitcherKeyPress(special: special, character: character, baseCharacter: base ?? character,
                         text: text ?? character, triggerHeld: held, shift: shift, otherModifier: other)
    }

    func testTabWithTriggerOpensAndMoves() {
        XCTAssertEqual(SwitcherKeys.decide(press(.tab), isOpen: false, isSearching: false), .handle(.next))
        XCTAssertEqual(SwitcherKeys.decide(press(.tab, shift: true), isOpen: false, isSearching: false), .handle(.previous))
        XCTAssertEqual(SwitcherKeys.decide(press(.tab, other: true), isOpen: false, isSearching: false), .pass)
        XCTAssertEqual(SwitcherKeys.decide(press(.tab, held: false), isOpen: false, isSearching: false), .pass)
    }

    func testClosedSwitcherLetsEverythingThrough() {
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "q"), isOpen: false, isSearching: false), .pass)
        XCTAssertEqual(SwitcherKeys.decide(press(.escape), isOpen: false, isSearching: false), .pass)
    }

    func testLetterShortcutsNeedTheTriggerHeld() {
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "q"), isOpen: true, isSearching: false), .handle(.quitApp))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "q", held: false), isOpen: true, isSearching: false),
                       .releaseAndPass, "⌘ was released but the event was missed: never quit")
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "w", other: true), isOpen: true, isSearching: false), .swallow)
    }

    func testShortcutsFollowTheLayoutNotTheKeyPosition() {
        // Turkish Q: "/" is Shift+7, and the ANSI slash key types ".".
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "/", base: "7", shift: true), isOpen: true, isSearching: false),
                       .handle(.beginSearch))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "."), isOpen: true, isSearching: false), .handle(.cancel),
                       "the key typing \".\" is ⌘. (cancel) wherever it is")
        // AZERTY: the key at the ANSI "Q" position types "a"; the real "q" quits.
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "a"), isOpen: true, isSearching: false), .swallow)
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "Q", base: "q", shift: true), isOpen: true, isSearching: false),
                       .handle(.quitApp))
    }

    func testSystemSwitcherConventions() {
        let back = SwitcherKeyPress(special: .backquote, triggerHeld: true)
        XCTAssertEqual(SwitcherKeys.decide(back, isOpen: true, isSearching: false), .handle(.previous))
        let forward = SwitcherKeyPress(special: .backquote, triggerHeld: true, shift: true)
        XCTAssertEqual(SwitcherKeys.decide(forward, isOpen: true, isSearching: false), .handle(.next))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "."), isOpen: true, isSearching: false), .handle(.cancel))
    }

    func testCMinimizesTheWholeAppAndHIsGone() {
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "c"), isOpen: true, isSearching: false), .handle(.minimizeApp))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "h"), isOpen: true, isSearching: false), .swallow)
    }

    func testNumbersGoToSpaces() {
        let two = SwitcherKeyPress(digit: 2, character: "2", baseCharacter: "2", text: "2", triggerHeld: true)
        XCTAssertEqual(SwitcherKeys.decide(two, isOpen: true, isSearching: false), .handle(.goToSpace(2)))
        XCTAssertEqual(SwitcherKeys.decide(two, isOpen: true, isSearching: true), .handle(.character("2")),
                       "digits are text while searching")
        XCTAssertEqual(SwitcherKeys.decide(two, isOpen: false, isSearching: false), .pass)
        // AZERTY number row types "é" without Shift; the position still means desktop 2.
        let azerty = SwitcherKeyPress(digit: 2, character: "é", baseCharacter: "é", triggerHeld: true)
        XCTAssertEqual(SwitcherKeys.decide(azerty, isOpen: true, isSearching: false), .handle(.goToSpace(2)))
    }

    func testCommandFStartsSearchOnAnyLayout() {
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "f"), isOpen: true, isSearching: false), .handle(.beginSearch))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "F", base: "f", shift: true), isOpen: true, isSearching: false),
                       .handle(.beginSearch))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "f", held: false), isOpen: true, isSearching: false), .releaseAndPass)
    }

    func testSearchTypesTextWithoutTheModifier() {
        XCTAssertEqual(SwitcherKeys.decide(press(nil, "q", text: "й", held: false), isOpen: true, isSearching: true),
                       .handle(.character("й")))
        XCTAssertEqual(SwitcherKeys.decide(press(.delete, held: false), isOpen: true, isSearching: true), .handle(.backspace))
        XCTAssertEqual(SwitcherKeys.decide(press(.escape, held: false), isOpen: true, isSearching: true), .handle(.cancel))
        XCTAssertEqual(SwitcherKeys.decide(press(nil, nil, held: false), isOpen: true, isSearching: true), .swallow)
    }

    func testNavigationKeys() {
        XCTAssertEqual(SwitcherKeys.decide(press(.left), isOpen: true, isSearching: false), .handle(.left))
        XCTAssertEqual(SwitcherKeys.decide(press(.returnKey), isOpen: true, isSearching: false), .handle(.confirm))
        XCTAssertEqual(SwitcherKeys.decide(press(.space), isOpen: true, isSearching: false), .handle(.confirm))
    }

    func testModifierRelease() {
        XCTAssertTrue(SwitcherKeys.modifierReleased(triggerHeld: false, isOpen: true, isSearching: false))
        XCTAssertFalse(SwitcherKeys.modifierReleased(triggerHeld: false, isOpen: true, isSearching: true))
        XCTAssertFalse(SwitcherKeys.modifierReleased(triggerHeld: true, isOpen: true, isSearching: false))
        XCTAssertFalse(SwitcherKeys.modifierReleased(triggerHeld: false, isOpen: false, isSearching: false))
    }
}

final class SpaceNavigationTests: XCTestCase {
    private let desktop1 = SpaceInfo(id: 3, isFullScreen: false, desktopNumber: 1, display: "A", isShown: false)
    private let claude = SpaceInfo(id: 681, isFullScreen: true, desktopNumber: nil, display: "A", isShown: false)
    private let chrome = SpaceInfo(id: 652, isFullScreen: true, desktopNumber: nil, display: "A", isShown: true)
    private var spaces: [SpaceInfo] { [desktop1, claude, chrome] }
    private let arrows = SpaceShortcuts(left: SystemShortcut(keyCode: 123, modifiers: 0x840000),
                                        right: SystemShortcut(keyCode: 124, modifiers: 0x840000), desktops: [:])

    private func win(_ id: WindowNumber, on space: UInt64, minimized: Bool = false) -> DockWindow {
        DockWindow(id: id, pid: 1, bundleID: "a", appName: "A", title: "", bounds: .zero,
                   isOnScreen: false, isMinimized: minimized, spaceIDs: [space])
    }

    func testGoesToTheMostRecentWindowOfThatSpace() {
        let windows = [win(1, on: 652), win(2, on: 681), win(3, on: 681)]
        XCTAssertEqual(SpaceNavigation.move(to: claude, spaces: spaces, windows: windows, shortcuts: arrows), .focus(2))
    }

    func testAWindowOnEveryDesktopDoesNotKeepYouWhereYouAre() {
        let everywhere = DockWindow(id: 9, pid: 1, bundleID: "a", appName: "A", title: "", bounds: .zero,
                                    isOnScreen: true, isMinimized: false, spaceIDs: [3, 652])
        XCTAssertEqual(SpaceNavigation.move(to: desktop1, spaces: spaces, windows: [everywhere, win(4, on: 3)],
                                            shortcuts: arrows), .focus(4))
        XCTAssertEqual(SpaceNavigation.move(to: desktop1, spaces: spaces, windows: [everywhere], shortcuts: arrows),
                       .press(SystemShortcut(keyCode: 123, modifiers: 0x840000), times: 2))
    }

    func testMinimizedWindowsDoNotCount() {
        let windows = [win(1, on: 3, minimized: true)]
        XCTAssertEqual(SpaceNavigation.move(to: desktop1, spaces: spaces, windows: windows, shortcuts: arrows),
                       .press(SystemShortcut(keyCode: 123, modifiers: 0x840000), times: 2))
    }

    func testEmptyDesktopPrefersItsOwnShortcut() {
        let numbered = SpaceShortcuts(left: arrows.left, right: arrows.right,
                                      desktops: [1: SystemShortcut(keyCode: 18, modifiers: 0x40000)])
        XCTAssertEqual(SpaceNavigation.move(to: desktop1, spaces: spaces, windows: [], shortcuts: numbered),
                       .press(SystemShortcut(keyCode: 18, modifiers: 0x40000), times: 1))
    }

    func testNoWayThereAndAlreadyThere() {
        let none = SpaceShortcuts(left: nil, right: nil, desktops: [:])
        XCTAssertEqual(SpaceNavigation.move(to: desktop1, spaces: spaces, windows: [], shortcuts: none), .none)
        XCTAssertEqual(SpaceNavigation.move(to: chrome, spaces: spaces, windows: [], shortcuts: arrows), .none)
    }

    func testParsesSystemShortcutsWithDefaults() {
        let parsed = SpaceShortcuts.parse([
            "79": ["enabled": NSNumber(value: 1), "value": ["parameters": [65535, 123, 8650752].map(NSNumber.init(value:))]],
            "81": ["enabled": NSNumber(value: 0)],
            "118": ["enabled": NSNumber(value: 1), "value": ["parameters": [65535, 18, 262144].map(NSNumber.init(value:))]],
        ])
        XCTAssertEqual(parsed.left, SystemShortcut(keyCode: 123, modifiers: 8650752))
        XCTAssertNil(parsed.right, "switched off")
        XCTAssertEqual(parsed.desktops, [1: SystemShortcut(keyCode: 18, modifiers: 262144)])
        let defaults = SpaceShortcuts.parse(nil)
        XCTAssertEqual(defaults.right?.keyCode, 124)
        XCTAssertTrue(defaults.desktops.isEmpty)
    }

    func testSpacesInMissionControlOrder() {
        let displays: [[String: Any]] = [[
            "Display Identifier": "A",
            "Current Space": ["ManagedSpaceID": NSNumber(value: 652)],
            "Spaces": [["ManagedSpaceID": NSNumber(value: 3), "type": NSNumber(value: 0)],
                       ["ManagedSpaceID": NSNumber(value: 681), "type": NSNumber(value: 4)],
                       ["ManagedSpaceID": NSNumber(value: 652), "type": NSNumber(value: 4)]],
        ]]
        XCTAssertEqual(SpaceDirectory.spaces(displays: displays, activeSpace: 652), spaces)
    }
}

final class DesktopStartTests: XCTestCase {
    private func space(_ id: UInt64, shown: Bool = false) -> SpaceInfo {
        SpaceInfo(id: id, isFullScreen: false, desktopNumber: Int(id), display: "A", isShown: shown)
    }

    func testFirstPressGoesBackToTheLastDesktop() {
        let spaces = [space(1), space(2, shown: true), space(3)]
        XCTAssertEqual(DesktopStart.selection(spaces: spaces, recent: [2, 3, 1], reverse: false), 2)
    }

    func testWithoutHistoryTheNextOneToTheRight() {
        let spaces = [space(1), space(2), space(3, shown: true)]
        XCTAssertEqual(DesktopStart.selection(spaces: spaces, recent: [], reverse: false), 0, "wraps around")
    }

    func testShiftSelectsTheLeftNeighbour() {
        let spaces = [space(1, shown: true), space(2), space(3)]
        XCTAssertEqual(DesktopStart.selection(spaces: spaces, recent: [1, 3], reverse: true), 2)
    }

    func testOneSpace() {
        XCTAssertEqual(DesktopStart.selection(spaces: [space(1, shown: true)], recent: [], reverse: false), 0)
    }
}

final class WindowLayoutTests: XCTestCase {
    private let laptop = DisplayInfo(id: "L", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                     visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    private let monitor = DisplayInfo(id: "M", frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440),
                                      visibleFrame: CGRect(x: 1440, y: 0, width: 2560, height: 1415))

    private func saved(_ frame: CGRect, on display: DisplayInfo?) -> SavedWindow {
        SavedWindow(bundleID: "a", appName: "A", title: "T", frame: frame, display: display?.id,
                    relativeFrame: display.map { WindowLayoutMath.relative(frame, in: $0.visibleFrame) })
    }

    func testSameDisplaysKeepTheExactFrame() {
        let frame = CGRect(x: 1600, y: 100, width: 1200, height: 800)
        XCTAssertEqual(WindowLayoutMath.resolve(saved(frame, on: monitor), displays: [laptop, monitor]), frame)
    }

    func testAHigherResolutionScalesTheWindowEvenIfItStillFits() {
        // Left half of the monitor, saved at 2560 wide; now the monitor runs at 3840.
        let frame = CGRect(x: 1440, y: 0, width: 1280, height: 1415)
        let sharper = DisplayInfo(id: "M", frame: CGRect(x: 1440, y: 0, width: 3840, height: 2160),
                                  visibleFrame: CGRect(x: 1440, y: 0, width: 3840, height: 2135))
        XCTAssertEqual(WindowLayoutMath.resolve(saved(frame, on: monitor), displays: [laptop, sharper]),
                       CGRect(x: 1440, y: 0, width: 1920, height: 2135))
    }

    func testMissingMonitorMovesItsWindowOntoTheLaptopProportionally() {
        // Right half of the monitor → right half of the laptop.
        let frame = CGRect(x: 1440 + 1280, y: 0, width: 1280, height: 1415)
        let result = WindowLayoutMath.resolve(saved(frame, on: monitor), displays: [laptop])
        XCTAssertEqual(result, CGRect(x: 720, y: 0, width: 720, height: 875))
    }

    func testOldLayoutsWithoutDisplayAreClampedOnScreen() {
        let offScreen = SavedWindow(bundleID: "a", appName: "A", title: "", frame: CGRect(x: 3000, y: 200, width: 800, height: 600))
        let result = WindowLayoutMath.resolve(offScreen, displays: [laptop])
        XCTAssertTrue(laptop.visibleFrame.contains(result))
        XCTAssertEqual(result.size, CGSize(width: 800, height: 600))
    }

    func testDisplaySetKeyIgnoresOrder() {
        XCTAssertEqual(WindowLayoutMath.displaySetKey([laptop, monitor]), WindowLayoutMath.displaySetKey([monitor, laptop]))
        XCTAssertNotEqual(WindowLayoutMath.displaySetKey([laptop]), WindowLayoutMath.displaySetKey([laptop, monitor]))
    }

    func testDisplayForAFrameIsTheOneShowingMostOfIt() {
        XCTAssertEqual(WindowLayoutMath.display(for: CGRect(x: 1300, y: 0, width: 600, height: 400), among: [laptop, monitor])?.id, "M")
        XCTAssertEqual(WindowLayoutMath.display(for: CGRect(x: -900, y: 0, width: 100, height: 100), among: [laptop, monitor])?.id, "L")
    }

    func testRecorderGivesTheLayoutFromBeforeTheChange() {
        var recorder = LayoutRecorder()
        let before = [saved(CGRect(x: 0, y: 0, width: 100, height: 100), on: laptop)]
        let piledUp = [saved(CGRect(x: 10, y: 10, width: 100, height: 100), on: laptop)]
        let t = Date(timeIntervalSince1970: 1000)
        recorder.record(before, at: t)
        recorder.record(piledUp, at: t.addingTimeInterval(9.5))
        XCTAssertEqual(recorder.layout(before: t.addingTimeInterval(8)), before)
    }

    func testUndoHistoryIsBoundedAndLastInFirstOut() {
        var history = LayoutHistory()
        for index in 0..<12 { history.push([saved(CGRect(x: index, y: 0, width: 10, height: 10), on: nil)]) }
        XCTAssertEqual(history.entries.count, 10)
        XCTAssertEqual(history.pop()?.first?.frame.minX, 11)
        XCTAssertNil(LayoutHistory().entries.first)
    }

    func testOldWorkspaceJSONStillLoads() throws {
        let json = #"{"version":1,"profiles":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Work","createdAt":0,"windows":[{"bundleID":"a","appName":"A","title":"T","frame":[[0,0],[10,10]]}]}]}"#
        let library = try JSONDecoder().decode(WorkspaceLibrary.self, from: Data(json.utf8))
        XCTAssertEqual(library.profiles.first?.windows.first?.display, nil)
        XCTAssertNil(library.profiles.first?.hotKey)
    }

    func testFreeHotKeyIsTheFirstUnusedNumber() {
        let profiles = [WorkspaceProfile(name: "A", windows: [], hotKey: 1), WorkspaceProfile(name: "B", windows: [], hotKey: 3)]
        XCTAssertEqual(WorkspaceProfile.freeHotKey(among: profiles), 2)
    }
}

final class PlacementCycleTests: XCTestCase {
    private let usable = CGRect(x: 0, y: 0, width: 1800, height: 1000)

    func testArrowCyclesHalfThirdTwoThirds() {
        let half = PlacementCycle.frame(for: .left, current: CGRect(x: 300, y: 300, width: 600, height: 400), usable: usable)
        XCTAssertEqual(half, CGRect(x: 0, y: 0, width: 900, height: 1000))
        let third = PlacementCycle.frame(for: .left, current: half, usable: usable)
        XCTAssertEqual(third, CGRect(x: 0, y: 0, width: 600, height: 1000))
        let twoThirds = PlacementCycle.frame(for: .left, current: third, usable: usable)
        XCTAssertEqual(twoThirds, CGRect(x: 0, y: 0, width: 1200, height: 1000))
        XCTAssertEqual(PlacementCycle.frame(for: .left, current: twoThirds, usable: usable), half, "wraps around")
    }

    func testRightAndVerticalSides() {
        XCTAssertEqual(PlacementCycle.frame(for: .right, current: .zero, usable: usable), CGRect(x: 900, y: 0, width: 900, height: 1000))
        XCTAssertEqual(PlacementCycle.frame(for: .up, current: .zero, usable: usable), CGRect(x: 0, y: 500, width: 1800, height: 500))
        XCTAssertEqual(PlacementCycle.frame(for: .down, current: .zero, usable: usable), CGRect(x: 0, y: 0, width: 1800, height: 500))
    }

    func testSlackForAppsThatRoundTheirSize() {
        // A terminal snapped to 894 instead of 900 wide still counts as the half.
        let third = PlacementCycle.frame(for: .left, current: CGRect(x: 0, y: 0, width: 894, height: 996), usable: usable)
        XCTAssertEqual(third.width, 600)
    }

    func testFillAndCenter() {
        XCTAssertEqual(PlacementCycle.frame(for: .fill, current: .zero, usable: usable), usable)
        XCTAssertEqual(PlacementCycle.frame(for: .center, current: CGRect(x: 0, y: 0, width: 800, height: 600), usable: usable),
                       CGRect(x: 500, y: 200, width: 800, height: 600))
    }

    func testMoveToAnotherDisplayKeepsTheProportions() {
        let laptop = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let monitor = CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        let leftHalf = CGRect(x: 0, y: 0, width: 720, height: 875)
        XCTAssertEqual(PlacementCycle.move(leftHalf, from: laptop, to: monitor), CGRect(x: 1440, y: 0, width: 1280, height: 1415))
    }
}

final class WindowRuleTests: XCTestCase {
    func testOnlyNewVisibleWindowsOfRuledAppsArePlaced() {
        let rules = [WindowRule(bundleID: "chrome", appName: "Chrome", placement: .leftHalf)]
        let added = [window(1, "chrome"), window(2, "notes"), window(3, "chrome", minimized: true)]
        let result = WindowRule.placements(for: added, rules: rules)
        XCTAssertEqual(result.map(\.window.id), [1])
        XCTAssertEqual(result.first?.placement, .leftHalf)
    }

    func testRulesRoundTripThroughJSON() throws {
        let rules = [WindowRule(bundleID: "a", appName: "A", placement: .fill)]
        XCTAssertEqual(try JSONDecoder().decode([WindowRule].self, from: JSONEncoder().encode(rules)), rules)
    }
}

final class RestoreReportTests: XCTestCase {
    private func saved(_ bundleID: String, _ name: String) -> SavedWindow {
        SavedWindow(bundleID: bundleID, appName: name, title: "", frame: .zero, display: nil, relativeFrame: nil)
    }

    func testNamesMissingAndWindowlessAppsOnceInLayoutOrder() {
        let layout = [saved("a", "Safari"), saved("b", "Notes"), saved("a", "Safari"), saved("c", "Mail")]
        let report = RestoreReport(saved: layout, missingBundleIDs: ["b"], placedBundleIDs: ["a"], placedWindows: 2)
        XCTAssertEqual(report.notInstalled, ["Notes"])
        XCTAssertEqual(report.withoutWindows, ["Mail"])
        XCTAssertEqual(report.savedWindows, 4)
        XCTAssertFalse(report.isComplete)
        XCTAssertFalse(report.placedNothing)
    }

    func testCompleteWhenEveryAppGotAWindowEvenIfFewerWindows() {
        let layout = [saved("a", "Safari"), saved("a", "Safari")]
        let report = RestoreReport(saved: layout, missingBundleIDs: [], placedBundleIDs: ["a"], placedWindows: 1)
        XCTAssertTrue(report.isComplete)
    }
}

final class StoredDataRecoveryTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "docklane.tests.recovery"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func backups(of key: String) -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("\(key).backup.") }.sorted()
    }

    func testDamagedLibraryIsBackedUpBeforeStartingOver() {
        let damaged = Data("{\"version\":1,\"profiles\":[".utf8)
        defaults.set(damaged, forKey: "workspaces")
        XCTAssertTrue(WorkspaceLibrary.load(from: defaults, key: "workspaces", now: now).profiles.isEmpty)
        let kept = backups(of: "workspaces")
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(defaults.data(forKey: kept[0]), damaged)
        // Saving afterwards replaces the key, not the backup.
        WorkspaceLibrary().save(to: defaults, key: "workspaces")
        XCTAssertEqual(defaults.data(forKey: kept[0]), damaged)
    }

    func testLibraryFromANewerVersionIsKept() {
        let newer = Data("{\"version\":9,\"profiles\":[]}".utf8)
        defaults.set(newer, forKey: "workspaces")
        _ = WorkspaceLibrary.load(from: defaults, key: "workspaces", now: now)
        XCTAssertEqual(backups(of: "workspaces").count, 1)
    }

    func testOneDamagedProfileDoesNotDropTheOthers() throws {
        var library = WorkspaceLibrary()
        library.profiles = [WorkspaceProfile(name: "Work", windows: []), WorkspaceProfile(name: "Home", windows: [])]
        var json = try XCTUnwrap(String(data: JSONEncoder().encode(library), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"name\":\"Home\"", with: "\"name\":42")
        defaults.set(Data(json.utf8), forKey: "workspaces")
        let loaded = WorkspaceLibrary.load(from: defaults, key: "workspaces", now: now)
        XCTAssertEqual(loaded.profiles.map(\.name), ["Work"])
        XCTAssertEqual(backups(of: "workspaces").count, 1)
    }

    func testReadableDataMakesNoBackup() {
        var library = WorkspaceLibrary()
        library.profiles = [WorkspaceProfile(name: "Work", windows: [])]
        library.save(to: defaults, key: "workspaces")
        XCTAssertEqual(WorkspaceLibrary.load(from: defaults, key: "workspaces", now: now), library)
        XCTAssertTrue(backups(of: "workspaces").isEmpty)
    }

    func testManualOrderAndLabelsAreDroppedInANewLoginSession() {
        let window = DockWindow(id: 7, pid: 1, bundleID: "a", appName: "A", title: "", bounds: .zero,
                                isOnScreen: true, isMinimized: false)
        var memory = LayoutMemory.load(from: defaults, key: "memory", session: "boot1-1")
        memory.move(7, before: nil, currentOrder: [3, 7])
        memory.setLabel("Mine", for: window)
        memory.save(to: defaults, key: "memory")

        let same = LayoutMemory.load(from: defaults, key: "memory", session: "boot1-1")
        XCTAssertEqual(same.manualOrder, [3, 7])
        XCTAssertEqual(same.label(for: window), "Mine")

        let next = LayoutMemory.load(from: defaults, key: "memory", session: "boot2-5")
        XCTAssertTrue(next.manualOrder.isEmpty)
        XCTAssertNil(next.label(for: window))
    }

    func testMemoryWithoutASessionIsAdoptedNotCleared() throws {
        let window = DockWindow(id: 7, pid: 1, bundleID: "a", appName: "A", title: "", bounds: .zero,
                                isOnScreen: true, isMinimized: false)
        var memory = LayoutMemory()
        memory.setLabel("Mine", for: window)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(memory)) as? [String: Any])
        json["session"] = nil
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "memory")
        XCTAssertEqual(LayoutMemory.load(from: defaults, key: "memory", session: "boot1-1").label(for: window), "Mine")
    }

    func testLoginSessionIsStableWithinAProcess() {
        XCTAssertEqual(LoginSession.current, LoginSession.current)
        XCTAssertFalse(LoginSession.current.hasSuffix("--1"))
    }
}

final class PermissionStateTests: XCTestCase {
    private let both = PermissionState(accessibility: true, screenRecording: true)

    func testNoChangeNoReaction() {
        XCTAssertEqual(PermissionState.reaction(from: both, to: both), PermissionState.Reaction())
    }

    func testLosingAccessibilityStopsTheKeyTapsOnly() {
        let reaction = PermissionState.reaction(from: both, to: PermissionState(accessibility: false, screenRecording: true))
        XCTAssertTrue(reaction.stopKeyTaps)
        XCTAssertFalse(reaction.stopCaptures)
        XCTAssertFalse(reaction.restartAccessibilityWork)
    }

    func testRegainingAccessibilityRestartsItsWork() {
        let reaction = PermissionState.reaction(from: PermissionState(accessibility: false, screenRecording: true), to: both)
        XCTAssertTrue(reaction.restartAccessibilityWork)
        XCTAssertFalse(reaction.stopKeyTaps)
    }

    func testScreenRecordingLossStopsCapturesAndReturnSuggestsRestart() {
        let without = PermissionState(accessibility: true, screenRecording: false)
        XCTAssertTrue(PermissionState.reaction(from: both, to: without).stopCaptures)
        let back = PermissionState.reaction(from: without, to: both)
        XCTAssertTrue(back.resumeCaptures)
        XCTAssertTrue(back.suggestRestart)
    }
}

final class SharedEdgeTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 1800, height: 1125)

    func testLeftEdgeNextToAnotherDisplayRevealsOnlyWhereNothingAdjoins() {
        // A 1080-high display to the left, aligned at the bottom: only the top 45 pt reveal.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let zones = PanelLayout.revealZones(edge: .left, screenFrame: main, otherScreens: [left])
        XCTAssertEqual(zones.count, 1)
        XCTAssertEqual(zones[0].minY, 1080)
        XCTAssertEqual(zones[0].maxY, 1125)
        XCTAssertFalse(zones.contains { $0.contains(CGPoint(x: 1, y: 500)) })
    }

    func testDisplayOnTheOtherSideChangesNothing() {
        let right = CGRect(x: 1800, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(PanelLayout.revealZones(edge: .left, screenFrame: main, otherScreens: [right]),
                       PanelLayout.revealZones(edge: .left, screenFrame: main))
    }

    func testDisplayInTheMiddleOfTheBottomEdgeSplitsTheStrip() {
        let below = CGRect(x: 600, y: -900, width: 600, height: 900)
        let zones = PanelLayout.revealZones(edge: .bottom, screenFrame: main, otherScreens: [below])
        XCTAssertEqual(zones.map(\.minX), [0, 1200])
        XCTAssertEqual(zones.map(\.maxX), [600, 1800])
    }

    func testFullyCoveredEdgeRevealsNothing() {
        let left = CGRect(x: -1800, y: -100, width: 1800, height: 1400)
        XCTAssertTrue(PanelLayout.revealZones(edge: .left, screenFrame: main, otherScreens: [left]).isEmpty)
    }
}

final class DiagnosticReportTests: XCTestCase {
    func testLinesAndHomeRedaction() {
        var report = DiagnosticReport()
        report.add("Version", "0.2.0 (12)")
        report.add("App", DiagnosticReport.redacted("/Users/someone/Downloads/Docklane.app", home: "/Users/someone"))
        XCTAssertEqual(report.text, "Version: 0.2.0 (12)\nApp: ~/Downloads/Docklane.app")
        XCTAssertEqual(DiagnosticReport.redacted("/Applications/Docklane.app", home: "/Users/someone"), "/Applications/Docklane.app")
        XCTAssertEqual(DiagnosticReport.redacted("/Users/someone2/x", home: "/Users/someone"), "/Users/someone2/x")
    }

    func testAge() {
        let now = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(DiagnosticReport.age(of: Date(timeIntervalSince1970: 88), now: now), "12 s ago")
        XCTAssertEqual(DiagnosticReport.age(of: nil, now: now), "never")
    }
}

/// Every user-facing literal in the app's sources must be in the string catalog; otherwise it
/// silently stays English in every other language.
final class CatalogCoverageTests: XCTestCase {
    func testEveryInterfaceStringIsInTheCatalog() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let catalogURL = root.appendingPathComponent("Localization/Localizable.xcstrings")
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
        let keys = Set(try XCTUnwrap(catalog["strings"] as? [String: Any]).keys)

        let sources = root.appendingPathComponent("Sources/Docklane")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)

        // The first string literal passed to these SwiftUI / Foundation calls is a catalog key.
        let call = /(?:Text|Toggle|Button|Label|Picker|Menu|DisclosureGroup|LabeledContent|confirmationDialog|\.help|String\(localized:|action:|title:|detail:|LocalizedStringKey =\s*)\(?\s*"((?:[^"\\]|\\.)*)"/
        let interpolation = /\\\((?:[^()]|\([^()]*\))*\)/
        var missing: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: call) {
                let literal = String(match.output.1)
                guard !literal.isEmpty, literal != "Docklane" else { continue }
                if literal.contains("\\(") {
                    let asObject = literal.replacing(interpolation, with: "%@")
                    let asNumber = literal.replacing(interpolation, with: "%lld")
                    if !keys.contains(asObject) && !keys.contains(asNumber) { missing.append(literal) }
                } else if !keys.contains(literal) {
                    missing.append(literal)
                }
            }
        }
        XCTAssertEqual(missing, [], "Add these to Localization/Localizable.xcstrings with all translations")
    }
}

final class UpdateCheckTests: XCTestCase {
    func testVersionsCompareNumerically() throws {
        let v = { (text: String) in try XCTUnwrap(SemanticVersion(text)) }
        XCTAssertLessThan(try v("0.9.0"), try v("0.10.0"))
        XCTAssertLessThan(try v("v0.1.0"), try v("0.1.1"))
        XCTAssertEqual(try v("1.2"), try v("v1.2.0"))
        XCTAssertEqual(try v("1.2.0-beta").description, "1.2.0")
        XCTAssertNil(SemanticVersion("dev"))
        XCTAssertNil(SemanticVersion("1..2"))
    }

    func testResultFromGitHubJSON() throws {
        let json = Data(#"{"tag_name":"v0.2.0","html_url":"https://github.com/mertdurukan/docklane/releases/tag/v0.2.0","draft":false}"#.utf8)
        let page = try XCTUnwrap(URL(string: "https://github.com/mertdurukan/docklane/releases/tag/v0.2.0"))
        XCTAssertEqual(UpdateCheck.result(current: "0.1.0", latestReleaseJSON: json), .available(try XCTUnwrap(SemanticVersion("0.2.0")), page: page))
        XCTAssertEqual(UpdateCheck.result(current: "0.2.0", latestReleaseJSON: json), .upToDate(try XCTUnwrap(SemanticVersion("0.2.0"))))
        XCTAssertEqual(UpdateCheck.result(current: "dev", latestReleaseJSON: json), .failed)
        XCTAssertEqual(UpdateCheck.result(current: "0.1.0", latestReleaseJSON: Data("{}".utf8)), .failed)
    }
}

final class RecentWindowsTests: XCTestCase {
    private func window(_ id: WindowNumber, minimized: Bool = false) -> DockWindow {
        DockWindow(id: id, pid: 1, bundleID: "a", appName: "A", title: "", bounds: .zero,
                   isOnScreen: !minimized, isMinimized: minimized)
    }

    func testMostRecentFirstUnknownInGivenOrderMinimizedLast() {
        var recent = RecentWindows()
        recent.focused(3)
        recent.focused(1)
        recent.focused(3)  // focused again: back to the front, not listed twice
        XCTAssertEqual(recent.order, [3, 1])
        let windows = [window(1), window(2), window(3), window(4, minimized: true), window(5)]
        XCTAssertEqual(recent.sorted(windows).map(\.id), [3, 1, 2, 5, 4])
    }

    func testKeepsAtMostTheLimit() {
        var recent = RecentWindows()
        for id in 1...WindowNumber(RecentWindows.limit + 5) { recent.focused(id) }
        XCTAssertEqual(recent.order.count, RecentWindows.limit)
        XCTAssertEqual(recent.order.first, WindowNumber(RecentWindows.limit + 5))
    }
}

final class WindowlessAppsTests: XCTestCase {
    private func window(_ id: WindowNumber, pid: pid_t, minimized: Bool = false) -> DockWindow {
        DockWindow(id: id, pid: pid, bundleID: "app\(pid)", appName: "App \(pid)", title: "t", bounds: .zero,
                   isOnScreen: !minimized, isMinimized: minimized)
    }

    func testStandInsForAppsWithoutWindowsByRecencyThenName() {
        let apps = [WindowlessApps.App(pid: 1, bundleID: "a", name: "Safari"),
                    WindowlessApps.App(pid: 2, bundleID: "b", name: "Xcode"),
                    WindowlessApps.App(pid: 3, bundleID: "c", name: "Keychain Access"),
                    WindowlessApps.App(pid: 4, bundleID: "d", name: "Calendar")]
        let standIns = WindowlessApps.standIns(apps: apps, windows: [window(10, pid: 1)], recentPIDs: [2])
        XCTAssertEqual(standIns.map(\.appName), ["Xcode", "Calendar", "Keychain Access"])
        XCTAssertTrue(standIns.allSatisfy(\.isAppWithoutWindows))
        XCTAssertEqual(standIns.map(\.displayTitle), ["Xcode", "Calendar", "Keychain Access"])
        XCTAssertFalse(window(10, pid: 1).isAppWithoutWindows)
    }

    func testFinderWithoutWindowsIsNotListed() {
        let apps = [WindowlessApps.App(pid: 1, bundleID: "com.apple.finder", name: "Finder"),
                    WindowlessApps.App(pid: 2, bundleID: "com.apple.dt.Xcode", name: "Xcode")]
        XCTAssertEqual(WindowlessApps.standIns(apps: apps, windows: [], recentPIDs: [1, 2]).map(\.appName), ["Xcode"])
    }

    func testAnAppWithOnlyMinimizedWindowsIsNotAStandIn() {
        let apps = [WindowlessApps.App(pid: 1, bundleID: "a", name: "Notes")]
        XCTAssertTrue(WindowlessApps.standIns(apps: apps, windows: [window(5, pid: 1, minimized: true)], recentPIDs: []).isEmpty)
    }

    func testStandInsGoBetweenOpenAndMinimizedWindows() {
        let standIn = DockWindow.appWithoutWindows(pid: 9, bundleID: "x", appName: "X")
        let ordered = [window(1, pid: 1), window(2, pid: 2), window(3, pid: 3, minimized: true)]
        XCTAssertEqual(WindowlessApps.inserting([standIn], into: ordered).map(\.id), [1, 2, standIn.id, 3])
        XCTAssertEqual(WindowlessApps.inserting([standIn], into: [window(1, pid: 1)]).map(\.id), [1, standIn.id])
    }
}

final class FullScreenExitTests: XCTestCase {
    // Measured with Claude leaving full screen: space 1058 → no space, unlisted → desktop 3.
    func testLandsOnlyWhenBackOnADesktop() {
        XCTAssertFalse(FullScreenExit.hasLanded(spaces: [1058], fullScreenSpaces: [1058], isListed: true))
        XCTAssertFalse(FullScreenExit.hasLanded(spaces: [], fullScreenSpaces: [1058], isListed: false))
        XCTAssertFalse(FullScreenExit.hasLanded(spaces: [3], fullScreenSpaces: [1058], isListed: false))
        XCTAssertTrue(FullScreenExit.hasLanded(spaces: [3], fullScreenSpaces: [1058], isListed: true))
    }
}

final class HoverGateTests: XCTestCase {
    // Measured: 9 of 10 ⌘Tab presses got a hover from the panel opening under a resting
    // pointer, and 7 of 10 then switched to the card under it instead of the selected one.
    func testPanelOpeningUnderARestingPointerDoesNotSelect() {
        var gate = HoverGate()
        gate.reset(at: CGPoint(x: 500, y: 400))
        XCTAssertFalse(gate.accepts(CGPoint(x: 500, y: 400)))
    }

    func testMovingThePointerSelects() {
        var gate = HoverGate()
        gate.reset(at: CGPoint(x: 500, y: 400))
        XCTAssertTrue(gate.accepts(CGPoint(x: 540, y: 400)))
    }

    func testCardsScrollingUnderAStillPointerDoNotSelect() {
        var gate = HoverGate()
        gate.reset(at: CGPoint(x: 500, y: 400))
        XCTAssertTrue(gate.accepts(CGPoint(x: 540, y: 400)))
        // The keyboard moved the selection and the grid scrolled under the pointer.
        gate.reset(at: CGPoint(x: 540, y: 400))
        XCTAssertFalse(gate.accepts(CGPoint(x: 540, y: 400)))
        XCTAssertTrue(gate.accepts(CGPoint(x: 541, y: 402)))
    }
}

final class FullScreenMemoryTests: XCTestCase {
    func testRestoresFullScreenOnceForWindowsSentToTheDockFromFullScreen() {
        var memory = FullScreenMemory()
        memory.remember(42)
        XCTAssertFalse(memory.takeRestore(7))
        XCTAssertTrue(memory.takeRestore(42))
        XCTAssertFalse(memory.takeRestore(42), "a later, ordinary restore stays windowed")
    }
}

final class FocusRequestsTests: XCTestCase {
    // Measured: ⌘Tab to Claude, then within 200 ms ⌘Tab Tab to ChatGPT. Claude's check 300 ms
    // later saw ChatGPT in front and pulled Claude back (6 of 6 runs ended on Claude).
    func testANewerRequestCancelsTheOlderRetry() {
        var requests = FocusRequests()
        let first = requests.begin()
        XCTAssertTrue(requests.isCurrent(first))
        let second = requests.begin()
        XCTAssertFalse(requests.isCurrent(first))
        XCTAssertTrue(requests.isCurrent(second))
    }
}

final class PressGestureTests: XCTestCase {
    func testAStillPressIsAClick() {
        let press = PressGesture(at: CGPoint(x: 10, y: 10))
        XCTAssertTrue(press.isClick(endingAt: CGPoint(x: 11, y: 10)))
    }

    // The live preview measured only the last drag step, so ending a drag with a pause
    // switched to the window as if it were clicked.
    func testADragEndingWithAPauseIsNotAClick() {
        var press = PressGesture(at: CGPoint(x: 10, y: 10))
        press.dragged(to: CGPoint(x: 60, y: 40))
        press.dragged(to: CGPoint(x: 120, y: 80))
        XCTAssertFalse(press.isClick(endingAt: CGPoint(x: 120, y: 80)))
    }

    func testADragBackToTheStartIsNotAClick() {
        var press = PressGesture(at: CGPoint(x: 10, y: 10))
        press.dragged(to: CGPoint(x: 60, y: 10))
        XCTAssertFalse(press.isClick(endingAt: CGPoint(x: 10, y: 10)))
    }
}

final class HangingAppsTests: XCTestCase {
    private func at(_ second: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(second)) }

    func testAnAppHangsWhenItStopsAnsweringForAWhile() {
        var apps = HangingApps()
        apps.note([1: true, 2: true, 3: false], at: at(0))
        for second in [5, 10] { apps.note([1: false, 2: true, 3: false], at: at(second)) }
        XCTAssertEqual(apps.hanging, [], "busy for a moment")
        apps.note([1: false, 2: true, 3: false], at: at(15))
        XCTAssertEqual(apps.hanging, [1], "3 never answered: it may not know the question")
        apps.note([1: true, 2: true, 3: false], at: at(20))
        XCTAssertEqual(apps.hanging, [], "it is back")
    }

    func testAPauseInAskingIsNoSilence() {
        var apps = HangingApps()
        apps.note([1: true], at: at(0))
        apps.note([1: false], at: at(5))
        apps.note([1: false], at: at(3600))
        XCTAssertEqual(apps.hanging, [], "nobody looked in between")
        apps.note([1: false], at: at(3605))
        XCTAssertEqual(apps.hanging, [1])
        apps.note([:], at: at(3610))
        XCTAssertEqual(apps.hanging, [], "it quit")
    }
}

final class UnresponsiveAppsTests: XCTestCase {
    // Measured: each Accessibility ask to a stopped app waited 0.27 s, on every ⌘Tab.
    func testAHungAppIsNotAskedAgainForAWhile() {
        var apps = UnresponsiveApps()
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(apps.isPaused(7, at: start))
        apps.noteUnanswered(7, at: start)
        XCTAssertTrue(apps.isPaused(7, at: start.addingTimeInterval(5)))
        XCTAssertFalse(apps.isPaused(7, at: start.addingTimeInterval(UnresponsiveApps.pause + 1)))
    }

    func testAnAnswerEndsThePause() {
        var apps = UnresponsiveApps()
        let start = Date(timeIntervalSince1970: 1000)
        apps.noteUnanswered(7, at: start)
        apps.noteAnswered(7)
        XCTAssertFalse(apps.isPaused(7, at: start))
    }
}

final class RunningAppsTests: XCTestCase {
    private struct App: Equatable { let pid: pid_t; let name: String }

    // Measured live: the direct lookup returned nil for running apps during desktop switches,
    // and the switch to the chosen window was dropped as if the app had quit.
    func testAnAppTheDirectLookupMissesIsFoundInTheRunningList() {
        let found = RunningApps.resolve(42, direct: { _ in nil },
                                        listed: { [App(pid: 7, name: "Other"), App(pid: 42, name: "Claude")] },
                                        pidOf: \.pid)
        XCTAssertEqual(found, App(pid: 42, name: "Claude"))
    }

    func testAnAppThatQuitIsNotFound() {
        XCTAssertNil(RunningApps.resolve(42, direct: { _ in nil }, listed: { [App(pid: 7, name: "Other")] }, pidOf: \.pid))
    }
}

final class FocusFollowUpTests: XCTestCase {
    // Measured live: ChatGPT became active with its full-screen window focused, while the
    // screen stayed on the space the switch started from; the check took that as done.
    func testAFocusedWindowOnASpaceNotShownOpensTheApp() {
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: true, placement: .fullScreen), .openApp)
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: true, placement: .desktop(2)), .openApp)
    }

    // Measured live: ⌥Tab to Spotify's desktop made Spotify frontmost, but Spotify reported no
    // focused window while its desktop was not shown; asking again never left the space.
    func testAnAppInFrontWithoutAFocusedWindowOnASpaceNotShownOpensTheApp() {
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: false, placement: .desktop(1)), .openApp)
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: false, placement: .fullScreen), .openApp)
    }

    func testAFocusedWindowInViewIsDone() {
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: true, placement: .current), .done)
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: true, placement: nil), .done)
    }

    func testAWindowWithoutFocusIsAskedAgain() {
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: true, hasFocus: false, placement: .current), .refocus)
        XCTAssertEqual(FocusFollowUp.decide(appIsFront: false, hasFocus: false, placement: .desktop(1)), .refocus)
    }
}
