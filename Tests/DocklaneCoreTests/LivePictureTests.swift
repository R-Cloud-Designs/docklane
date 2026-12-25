import CoreVideo
import XCTest
@testable import Docklane

final class LivePictureTests: XCTestCase {
    private func frame(_ width: Int, _ height: Int, spot: (x: Int, y: Int)? = nil, padding: UInt8 = 0) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let frame = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(frame)), row = CVPixelBufferGetBytesPerRow(frame)
        for y in 0..<height {
            memset(bytes + y * row, Int32(padding), row)
            memset(bytes + y * row, 90, width * 4)
        }
        if let spot { memset(bytes + spot.y * row + spot.x * 4, 200, 4) }
        return frame
    }

    func testOnlyFramesThatLookDifferentAreDrawn() throws {
        var news = FrameNews()
        XCTAssertTrue(news.isNew(try frame(101, 50)), "the first one")
        XCTAssertFalse(news.isNew(try frame(101, 50)))
        XCTAssertFalse(news.isNew(try frame(101, 50, padding: 7)), "what is beside the picture does not count")
        XCTAssertTrue(news.isNew(try frame(101, 50, spot: (100, 49))), "one pixel in the last corner")
        XCTAssertFalse(news.isNew(try frame(101, 50, spot: (100, 49))))
        XCTAssertTrue(news.isNew(try frame(101, 50)), "and back")
        XCTAssertTrue(news.isNew(try frame(101, 51)), "the preview has another size")
        let reused = try frame(101, 51)
        XCTAssertFalse(news.isNew(reused))
    }

    func testAComparisonIsCheap() throws {
        let one = try frame(2000, 1400), other = try frame(2000, 1400)
        var news = FrameNews()
        _ = news.isNew(one)
        let start = ContinuousClock.now
        for _ in 0..<60 { XCTAssertFalse(news.isNew(other)) }
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(200), "a second of a large still preview")
    }
}
