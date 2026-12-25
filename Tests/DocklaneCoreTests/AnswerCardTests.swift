import AppKit
import SwiftUI
import XCTest
@testable import Docklane
@testable import DocklaneCore

/// The real card in a window behind all others, clicked with events of the app itself.
@MainActor
final class AnswerCardTests: XCTestCase {
    private var chosen: [Int] = []
    private var opened = 0

    private func makeWindow(answered: Int? = nil, isByHand: Bool = true) throws -> NSWindow {
        let line = #"{"op":"marks","marks":[{"id":1,"state":"needs","key":"q","choices":["Yes","No"]}]}"#
        guard case .marks(let marks, _) = LinkRequest(line: Data(line.utf8)) else { throw XCTSkip("no mark") }
        _ = NSApplication.shared
        let card = AnswerCard(question: try XCTUnwrap(marks[0].question), line: nil, answered: answered, fontSize: 12, isWide: false,
                              isByHand: { _ in isByHand }, choose: { self.chosen.append($0) }, open: { self.opened += 1 })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 36), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: card.frame(width: 200, height: 36))
        window.orderBack(nil)
        return window
    }

    private func click(_ window: NSWindow, x: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 18), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
    }

    func testAClickAnswersOnceTheTileRests() async throws {
        let window = try makeWindow()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))
        try click(window, x: 150)
        XCTAssertEqual(chosen, [], "too early: the tile only just came here")
        try await Task.sleep(for: .milliseconds(900))
        try click(window, x: 150)
        try click(window, x: 50)
        XCTAssertEqual(chosen, [1, 0])
        XCTAssertEqual(opened, 0)
    }

    @MainActor
    private final class Step: ObservableObject { @Published var line = "Next page" }

    /// The step of a task that runs is another one every second, on one row or on more.
    private struct Running: View {
        @ObservedObject var step: Step
        let question: LinkMark.Question
        let choose: (Int) -> Void

        var body: some View {
            AnswerCard(question: question, line: step.line, isStep: true, answered: nil, fontSize: 12, isWide: false,
                       isByHand: { _ in true }, choose: choose, open: {})
                .frame(width: 160, height: 120, alignment: .bottom)
        }
    }

    func testAStopTakesAClickWhileTheStepsChange() async throws {
        let step = Step(), marks = #"{"op":"marks","marks":[{"id":1,"state":"working","key":"s","choices":["Stop"]}]}"#
        guard case .marks(let marks, _) = LinkRequest(line: Data(marks.utf8)) else { return XCTFail("no mark") }
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Running(step: step, question: try XCTUnwrap(marks[0].question)) { self.chosen.append($0) })
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(900))
        for turn in 0..<5 {
            step.line = turn.isMultiple(of: 2) ? "Looks for the button that goes to the next page of the book" : "Next page"
            try await Task.sleep(for: .milliseconds(350))
        }
        try click(window, x: 80)
        XCTAssertEqual(chosen, [0])
    }

    func testAClickOfAProgramOnlyOpensTheWindow() async throws {
        let window = try makeWindow(isByHand: false)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(900))
        try click(window, x: 150)
        XCTAssertEqual(chosen, [])
        XCTAssertEqual(opened, 1)
    }

    func testAnAnsweredQuestionTakesNoClick() async throws {
        let window = try makeWindow(answered: 0)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(900))
        try click(window, x: 150)
        XCTAssertEqual(chosen, [])
        XCTAssertEqual(opened, 0)
    }

    func testWhoMadeTheClick() throws {
        func event(_ type: CGEventType, madeBy program: Int64) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left))
            event.setIntegerValueField(.eventSourceUnixProcessID, value: program)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        XCTAssertTrue(AnswerCard.isByHand(try event(.leftMouseUp, madeBy: 0)))
        XCTAssertFalse(AnswerCard.isByHand(try event(.leftMouseUp, madeBy: 4242)))
        XCTAssertFalse(AnswerCard.isByHand(try event(.mouseMoved, madeBy: 0)))
        XCTAssertFalse(AnswerCard.isByHand(nil))
    }
}
