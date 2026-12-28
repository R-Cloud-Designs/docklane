import os
import XCTest
@testable import Docklane
@testable import DocklaneCore

private func window(_ id: WindowNumber, _ bundleID: String = "app", app: String = "App", title: String = "", onScreen: Bool = true,
                    minimized: Bool = false, spaces: [UInt64] = []) -> DockWindow {
    DockWindow(id: id, pid: 501, bundleID: bundleID, appName: app, title: title, bounds: .zero,
               isOnScreen: onScreen, isMinimized: minimized, spaceIDs: spaces)
}

private func request(_ text: String) -> LinkRequest? { LinkRequest(line: Data(text.utf8)) }

private func marks(_ text: String) -> [LinkMark] {
    guard case .marks(let marks, _) = request(#"{"op":"marks","marks":\#(text)}"#) else { return [] }
    return marks
}

final class LinkTests: XCTestCase {
    func testRequests() {
        XCTAssertEqual(request(#"{"op":"windows"}"#), .windows)
        XCTAssertEqual(request(#"{"op":"focus","id":1234}"#), .focus(1234))
        XCTAssertEqual(request(#"{"op":"follows"}"#), .follows)
        XCTAssertEqual(request(#"{"op":"marks","marks":[]}"#), .marks([]))
        let two = marks(#"[{"id":7,"state":"working","line":"Writes"},{"bundle":"app","state":"needs"}]"#)
        XCTAssertEqual(two.map(\.id), [7, nil])
        XCTAssertEqual(two.map(\.bundle), [nil, "app"])
        XCTAssertEqual(two.map(\.state), [.working, .needs])
        XCTAssertEqual(two.map(\.line), ["Writes", nil])
    }

    func testEverythingElseIsNoRequest() {
        for text in ["", "nonsense", "[]", "{}", "null", #"{"op":7}"#, #"{"op":"quit"}"#, #"{"op":"focus"}"#,
                     #"{"op":"focus","id":-1}"#, #"{"op":"focus","id":99999999999}"#, #"{"op":"focus","id":"1"}"#,
                     #"{"op":"marks"}"#, #"{"op":"marks","marks":7}"#, String(repeating: "[", count: 60_000)] {
            XCTAssertNil(request(text), String(text.prefix(60)))
        }
        XCTAssertNil(LinkRequest(line: Data([0xFF, 0x00, 0xC3])))
    }

    func testAMarkThatCannotBeReadDoesNotTakeTheOthersAlong() {
        for bad in [#"{"id":1,"state":"asleep"}"#, #"{"id":1}"#, #"{"state":"done"}"#, #"{"id":"1","state":"done"}"#, "7", "null", "[]"] {
            XCTAssertEqual(marks(#"[{"id":7,"state":"needs"},\#(bad),{"id":8,"state":"done"}]"#).map(\.id), [7, 8], bad)
            // Nothing old stays on the tiles.
            XCTAssertEqual(request(#"{"op":"marks","marks":[\#(bad)]}"#), .marks([], skipped: 1), bad)
        }
    }

    func testLineOfAMarkIsShortAndOneLine() {
        XCTAssertEqual(marks(#"[{"id":1,"state":"needs","line":" Shall I\nsave it? "}]"#).first?.line, "Shall I save it?")
        XCTAssertNil(marks(#"[{"id":1,"state":"needs","line":" \n"}]"#)[0].line)
        let long = String(repeating: "a", count: 5000)
        XCTAssertEqual(marks(#"[{"id":1,"state":"needs","line":"\#(long)"}]"#)[0].line?.count, 200)
    }

    func testProgressAndEndAreKeptOnlyWhenTheyMakeSense() {
        let good = marks(#"[{"id":1,"state":"working","progress":0.4,"endsMs":1798000000000},{"id":2,"state":"done","progress":1},{"id":3,"state":"working"}]"#)
        XCTAssertEqual(good.map(\.progress), [0.4, 1, nil])
        XCTAssertEqual(good.map(\.endsMs), [1_798_000_000_000, nil, nil])
        for extra in [#""progress":1.01,"endsMs":0"#, #""progress":-0.1,"endsMs":-5"#, #""progress":"half","endsMs":1e300"#,
                      #""progress":null,"endsMs":null"#] {
            let mark = marks(#"[{"id":1,"state":"working","line":"Writes",\#(extra)}]"#).first
            XCTAssertEqual(mark?.line, "Writes", "the mark stays: \(extra)")
            XCTAssertNil(mark?.progress, extra)
            XCTAssertNil(mark?.endsMs, extra)
        }
    }

    func testAQuestionIsKeptWholeOrNotAtAll() throws {
        let good = marks(#"[{"id":1,"state":"needs","line":"Keep it?","key":"q-81","choices":["Yes","No"]},{"id":2,"state":"working","key":"s","choices":["Stop"]}]"#)
        XCTAssertEqual(good.map(\.question?.key), ["q-81", "s"])
        XCTAssertEqual(good.map(\.question?.choices), [["Yes", "No"], ["Stop"]])
        let long = String(repeating: "a", count: 49)
        for extra in [#""choices":["Yes"]"#, #""key":"q""#, #""key":"","choices":["Yes"]"#, #""key":7,"choices":["Yes"]"#,
                      #""key":"q","choices":[]"#, #""key":"q","choices":["1","2","3","4","5"]"#, #""key":"q","choices":"Yes""#,
                      #""key":"q","choices":["Yes"," "]"#, #""key":"q","choices":["Yes\nNo"]"#, #""key":"q","choices":["\#(long)"]"#] {
            let mark = try XCTUnwrap(marks(#"[{"id":1,"state":"needs","line":"Keep it?",\#(extra)}]"#).first, "the mark stays: \(extra)")
            XCTAssertEqual(mark.line, "Keep it?")
            XCTAssertNil(mark.question, extra)
        }

        var all = LinkMarks()
        all.set(good, client: 4)
        XCTAssertEqual(all.client(of: good[0]), 4)
        XCTAssertTrue(all.asks("q-81", client: 4))
        XCTAssertFalse(all.asks("q-81", client: 5))
        all.set([good[1]], client: 4)
        XCTAssertNil(all.client(of: good[0]))
        XCTAssertFalse(all.asks("q-81", client: 4))
    }

    func testMarksGoToTheirTile() {
        var all = LinkMarks()
        all.set(marks(#"[{"id":1,"state":"working"},{"bundle":"b","state":"done"},{"id":3,"state":"needs"}]"#), client: 1)
        func state(_ windows: DockWindow..., carriers: Set<WindowNumber> = []) -> LinkMark.State? {
            all.mark(for: windows, badgeCarriers: carriers)?.state
        }
        XCTAssertEqual(state(window(1)), .working)
        XCTAssertNil(state(window(2)))
        XCTAssertEqual(state(window(4, "b"), carriers: [4]), .done)
        XCTAssertNil(state(window(5, "b"), carriers: [4]), "one tile speaks for the app, as with badges")
        XCTAssertEqual(state(window(1), window(3), window(4, "b"), carriers: [4]), .needs, "a group shows the loudest")
        XCTAssertEqual(state(window(1), window(4, "b"), carriers: [4]), .done)

        all.set(marks(#"[{"id":2,"state":"done"}]"#), client: 1)
        XCTAssertNil(state(window(1)), "each call replaces all marks")
        XCTAssertEqual(state(window(2)), .done)
        XCTAssertTrue(all.contains(marks(#"[{"id":2,"state":"done"}]"#)[0]))
        XCTAssertFalse(all.contains(marks(#"[{"id":2,"state":"done","line":"Again"}]"#)[0]), "news, not the mark that was read")
        all.set([], client: 1)
        XCTAssertEqual(all, LinkMarks())
    }

    func testAppsThatCall() {
        var all = LinkMarks()
        all.set(marks(#"[{"bundle":"asks","state":"needs"},{"bundle":"works","state":"working"},{"id":1,"bundle":"window","state":"needs"}]"#), client: 1)
        all.set(marks(#"[{"bundle":"ready","state":"done"}]"#), client: 2)
        XCTAssertEqual(all.callingApps(), ["asks", "ready"], "work, and what a window asks, need no tile of their own")
        all.set(marks(#"[{"bundle":"works","state":"working","key":"q","choices":["Stop"]}]"#), client: 3)
        XCTAssertEqual(all.callingApps(), ["asks", "ready", "works"], "work that can be stopped always has a tile")
        let app = DockWindow.appWithoutWindows(pid: 9, bundleID: "asks", appName: "Asks")
        XCTAssertEqual(all.mark(for: [app], badgeCarriers: [app.id])?.state, .needs)
    }

    func testAQuestionThatIsAskedElsewhereDoesNotCall() {
        let all = marks(#"[{"bundle":"a","state":"needs","quiet":true,"key":"q","choices":["Yes"]},{"bundle":"b","state":"needs"},{"bundle":"c","state":"needs","quiet":false},{"bundle":"d","state":"needs","quiet":"yes"},{"bundle":"e","state":"done","quiet":true},{"bundle":"f","state":"working","quiet":true,"key":"s","choices":["Stop"]},{"bundle":"g","state":"working"}]"#)
        XCTAssertEqual(all.map(\.calls), [false, true, true, true, true, false, false], "only a question can be quiet")
        XCTAssertEqual(all[0].question?.choices, ["Yes"], "it can still be answered here")
        XCTAssertEqual(all.map(\.isTask), [true, false, false, false, false, true, true], "a pin stays aside while the task waits for its answer")
        XCTAssertEqual(all.map(\.holdsWindow), [true, false, false, false, false, true, false], "pointing at the tile then moves no window")

        // As Sundial sends it: the task works, asks on its own card, and works again.
        var task = LinkMarks()
        let steps = [#"[{"id":7,"bundle":"web","state":"working","key":"t","choices":["Stop"]}]"#,
                     #"[{"bundle":"gnomon","state":"needs","quiet":true,"key":"q","choices":["Yes"]},{"id":7,"bundle":"web","state":"needs","quiet":true}]"#,
                     #"[{"id":7,"bundle":"web","state":"working","key":"t","choices":["Stop"]}]"#, #"[{"bundle":"web","state":"watched"}]"#]
        let seen = steps.map { step -> Bool in
            task.set(marks(step), client: 1)
            let mark = task.mark(for: [window(7, "web")], badgeCarriers: [], open: [7])
            XCTAssertEqual(task.appsThatAsk, mark?.isQuiet == true ? ["gnomon"] : [], "the app with the card, not the page")
            XCTAssertEqual(mark?.isTask, mark?.holdsWindow)
            return mark?.isTask == true
        }
        XCTAssertEqual(seen, [true, true, true, false])
        var kept = LinkMarks()
        kept.set(all, client: 1)
        XCTAssertEqual(kept.callingApps(), ["b", "c", "d", "e", "f"], "no tile of its own, but a Stop keeps one")
        XCTAssertEqual(kept.mark(for: [window(1, "a")], badgeCarriers: [1])?.state, .needs, "the app's own tile shows it")
    }

    func testAWatchedWindowShowsNothingAndNeedsNoGuess() {
        var all = LinkMarks()
        all.set(marks(#"[{"id":1,"bundle":"term","state":"watched"},{"bundle":"chats","state":"watched"},{"bundle":"chats","state":"needs"},{"bundle":"mail","state":"needs"},{"id":7,"bundle":"notes","state":"done"}]"#), client: 1)
        let open: Set<WindowNumber> = [1, 2, 3, 4, 5, 7]
        XCTAssertNil(all.mark(for: [window(1, "term")], badgeCarriers: [1], open: open))
        XCTAssertEqual(all.callingApps(open: open), ["chats", "mail"])
        XCTAssertEqual(all.mark(for: [window(3, "chats")], badgeCarriers: [3], open: open)?.state, .needs, "the news is louder")

        func knows(_ id: WindowNumber, _ bundle: String, orApp: Bool = true) -> Bool { all.knows(window(id, bundle), orApp: orApp, open: open) }
        XCTAssertTrue(knows(1, "term"))
        XCTAssertFalse(knows(2, "term"), "another window of a terminal can hold a build")
        XCTAssertTrue(knows(3, "chats"))
        XCTAssertTrue(knows(4, "chats"), "every window of an app that is watched")
        XCTAssertFalse(knows(4, "chats", orApp: false), "the user follows this very window")
        XCTAssertFalse(knows(5, "mail"), "only what is watched")
        XCTAssertTrue(knows(7, "notes"), "a window with any mark")
    }

    func testOnlyWorkCanBePaused() {
        let all = marks(#"[{"id":1,"state":"working","paused":true},{"id":2,"state":"working","paused":"yes"},{"id":3,"state":"working"},{"id":4,"state":"needs","paused":true}]"#)
        XCTAssertEqual(all.map(\.isPaused), [true, false, false, false])
    }

    func testPrivateBrowserWindowsAreNamedAsFarAsKnown() throws {
        XCTAssertEqual(["Google Chrome", "Safari", "Zen Browser", "Notes", "Search", "Marchrome"].map(BrowserPrivacy.isBrowser),
                       [true, true, true, false, false, false])
        let chrome = window(1, "com.google.Chrome", app: "Google Chrome", title: "Puzzles")
        XCTAssertEqual(["Puzzles - Google Chrome (Incognito)", "Puzzles - Chrome (Privé)", "Puzzles - Google Chrome"]
            .map { BrowserPrivacy.isPrivate(chrome, voiceOverTitle: $0) }, [true, true, false])
        for text in ["Puzzles - Google Chrome (anonym)", "Puzzles - Google Chrome（シークレット モード）", "(x) Puzzles - Google Chrome",
                     "Puzzles - Google Chrome (Guest)", "Puzzles - Google Chrome - Ann", "Puzzles", "Other - Google Chrome", "", nil] {
            XCTAssertNil(BrowserPrivacy.isPrivate(chrome, voiceOverTitle: text), "a word we do not know: \(text ?? "none")")
        }
        let trick = window(1, "com.google.Chrome", app: "Google Chrome", title: "Puzzles - Google Chrome - Ann")
        XCTAssertNil(BrowserPrivacy.isPrivate(trick, voiceOverTitle: "Puzzles - Google Chrome - Ann - Google Chrome (anonym)"), "a page can hold the name")
        XCTAssertNil(BrowserPrivacy.isPrivate(window(1, "com.apple.Safari", app: "Safari", title: "Puzzles"), voiceOverTitle: "Puzzles - Safari"))
        XCTAssertNil(BrowserPrivacy.isPrivate(window(1, "company.thebrowser.Browser", app: "Arc", title: "A"), voiceOverTitle: "A - Architecture"))
        XCTAssertTrue(BrowserPrivacy.webApps.contains("com.apple.Safari"))
        let surfer = window(1, "surf", app: "Surfer", title: "Puzzles")
        XCTAssertTrue(LinkPrivacy(webApps: ["surf"]).hidesTitle(of: surfer), "a browser with a name nobody knows")
        XCTAssertTrue(LinkPrivacy(isPrivate: [1: false], blurred: ["surf": "Surfer"]).hidesTitle(of: surfer), "blurred, though not private")
        let line = LinkReply.windows([window(1), window(2), window(3)], spaces: [], focused: nil,
                                     privacy: LinkPrivacy(isPrivate: [1: true, 2: false], blurred: ["com.example.bank": "Bank"])).line
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        XCTAssertEqual((reply["windows"] as? [[String: Any]])?.map { $0["private"] as? Bool }, [true, false, nil])
        XCTAssertEqual(reply["blurred"] as? [String: String], ["com.example.bank": "Bank"])
    }

    private let mixed = [window(1, "web", app: "Google Chrome", title: "Secret"), window(2, "web", app: "Google Chrome", title: "Puzzles"),
                         window(3, "web", app: "Google Chrome", title: "Secret"), window(4, "bank", app: "Bank", title: "Secret"),
                         window(5, "notes", app: "Notes", title: "Ideas")]
    private let privacy = LinkPrivacy(isPrivate: [1: true, 2: false], blurred: ["bank": "Bank"])
    /// A private window, a normal one, one nobody could look at, a blurred app and a normal app.
    private let told: [String?] = ["", "Puzzles", "", "", "Ideas"]

    private func check(_ windows: [[String: Any]]?, line: UInt = #line) {
        XCTAssertEqual(windows?.map { $0["title"] as? String }, told, line: line)
        XCTAssertEqual(windows?.map { $0["private"] as? Bool }, [true, false, nil, nil, nil], line: line)
        XCTAssertEqual(windows?.map { $0["id"] as? Int }, [1, 2, 3, 4, 5], line: line)
        XCTAssertEqual(windows?.map { $0["app"] as? String }, mixed.map { $0.appName as String? }, line: line)
        XCTAssertEqual(windows?.map { $0["bundle"] as? String }, mixed.map { $0.bundleID as String? }, line: line)
    }

    private func object(_ reply: LinkReply) throws -> [String: Any] {
        XCTAssertFalse(String(decoding: reply.line, as: UTF8.self).contains("Secret"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply.line) as? [String: Any])
    }

    func testTheListOfWindowsHidesTitlesThatAreNotToBeTold() throws {
        check(try object(.windows(mixed, spaces: [], focused: nil, privacy: privacy))["windows"] as? [[String: Any]])
    }

    func testTheListOfFollowsHidesTitlesThatAreNotToBeTold() throws {
        check(try object(.follows(mixed, spaces: [], focused: nil, privacy: privacy))["follows"] as? [[String: Any]])
    }

    func testTheCountForTheLogHoldsOnlyNumbers() {
        XCTAssertEqual(privacy.count(of: Array(mixed.prefix(3))), "Google Chrome 3 (no title 2, private false 1)")
        XCTAssertEqual(privacy.count(of: []), "")
    }

    func testAPinIsFoundOnlyWhenItsWindowIsTheSameForSure() throws {
        let one = window(7, "notes"), frame = CGRect(x: 1, y: 2, width: 300, height: 200)
        let memory = PinMemory([try XCTUnwrap(PinMemory.Pin(one, frame: frame, start: 100))], session: "s")
        let copy = try JSONDecoder().decode(PinMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(copy, memory)
        func found(_ window: DockWindow, session: String = "s", start: Int64? = 100) -> Int {
            copy.found(among: [window], session: session) { _ in start }.count
        }
        XCTAssertEqual(copy.found(among: [window(1), one], session: "s") { _ in 100 }.map(\.frame), [frame])
        XCTAssertEqual(found(one), 1)
        XCTAssertEqual(found(window(8, "notes")), 0, "another window of the app")
        XCTAssertEqual(found(window(7, "mail")), 0, "another app")
        XCTAssertEqual(found(one, start: 101), 0, "the app was started again")
        XCTAssertEqual(found(one, start: nil), 0)
        XCTAssertEqual(found(one, session: "t"), 0, "another login")
        XCTAssertNotNil(PinMemory.start(of: getpid()))
        XCTAssertEqual(PinMemory.start(of: getpid()), PinMemory.start(of: getpid()))
        XCTAssertNil(PinMemory.start(of: 99_999_999))
    }

    @MainActor func testTheAgentStartsAtLoginAndAfterACrashOnly() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Resources/\(LoginItem.label).plist").standardizedFileURL
        let agent = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? NSDictionary)
        XCTAssertEqual(agent, ["Label": LoginItem.label, "BundleProgram": "Contents/MacOS/Docklane", "RunAtLoad": true, "KeepAlive": ["Crashed": true],
                               "AssociatedBundleIdentifiers": "io.github.mertdurukan.docklane", "LimitLoadToSessionType": "Aqua",
                               "ProcessType": "Interactive"] as NSDictionary)
        XCTAssertFalse(LoginItem.isWatched)
        XCTAssertEqual(LoginItem.watchedCopy(in: "x = {\n\tstate = running\n\n\tpid = 4711\n\tlast exit code = 0\n}"), 4711)
        XCTAssertNil(LoginItem.watchedCopy(in: "x = {\n\tstate = not running\n\truns = 3\n}"))
        XCTAssertNil(LoginItem.watchedCopy(in: ""))
    }

    func testBadEndsAreCountedForFiveMinutes() throws {
        let name = "docklane-test-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date()
        func start(_ pid: pid_t, _ seconds: Double, alive: pid_t = 0) -> Int {
            CrashCount.started(in: defaults, as: pid, at: now.addingTimeInterval(seconds)) { $0 == alive }
        }
        XCTAssertEqual(start(1, 0), 0)
        CrashCount.ended(in: defaults, as: 1)
        XCTAssertEqual(start(2, 1), 0, "it said goodbye")
        XCTAssertEqual([start(3, 2), start(4, 12), start(5, 22)], [1, 2, 3])
        CrashCount.ended(in: defaults, as: 5)
        XCTAssertEqual(start(6, 30), 3, "they still count")
        XCTAssertEqual(start(7, 31, alive: 6), 3, "two for a moment are no bad end")
        CrashCount.ended(in: defaults, as: 6)
        XCTAssertEqual(start(8, 32), 4, "the goodbye of the old one was not that of the new one")
        CrashCount.ended(in: defaults, as: 8)
        XCTAssertEqual(start(9, 400), 0)
    }

    func testSavedDisplayLayoutsKeepNoHiddenTitles() throws {
        let name = "docklane-test-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var store = DisplayLayoutStore()
        store.layouts["one"] = mixed.map { SavedWindow(bundleID: $0.bundleID, appName: $0.appName, title: $0.title, frame: CGRect(x: 1, y: 2, width: 3, height: 4), display: "a") }
        store.save(to: defaults, key: "k") { $0.bundleID != "notes" }
        XCTAssertFalse(String(decoding: try XCTUnwrap(defaults.data(forKey: "k")), as: UTF8.self).contains("Secret"))
        let saved = try XCTUnwrap(DisplayLayoutStore.load(from: defaults, key: "k").layouts["one"])
        XCTAssertEqual(saved.map(\.title), ["", "", "", "", "Ideas"])
        XCTAssertEqual(saved.map(\.frame), store.layouts["one"]?.map(\.frame), "the place stays")
        XCTAssertEqual(saved.map(\.display), store.layouts["one"]?.map(\.display))
        XCTAssertEqual(store.layouts["one"]?[0].title, "Secret", "while Docklane runs it still knows them")
    }

    func testTheExactLinesOfAFollow() {
        func line(_ index: Int) -> String {
            String(decoding: LinkReply.follow(isOn: true, mixed[index], spaces: [], focused: nil, privacy: privacy).line, as: UTF8.self)
        }
        func expected(_ id: Int, _ title: String, _ flag: String) -> String {
            #"{"event":"follow","on":true,"window":{"app":"Google Chrome","bundle":"web","current":true,"desktop":null,"focused":false,"fullScreen":false,"id":\#(id),"minimized":false,"pid":501,\#(flag)"title":"\#(title)"}}"# + "\n"
        }
        XCTAssertEqual(line(0), expected(1, "", #""private":true,"#))
        XCTAssertEqual(line(1), expected(2, "Puzzles", #""private":false,"#))
        XCTAssertEqual(line(2), expected(3, "", ""), "not known: no flag and no title")
    }

    func testAFollowHidesATitleThatIsNotToBeTold() throws {
        for isOn in [true, false] {
            check(try mixed.map { try XCTUnwrap(object(.follow(isOn: isOn, $0, spaces: [], focused: nil, privacy: privacy))["window"] as? [String: Any]) })
        }
    }

    func testAMarkOfAWindowThatIsGoneIsAboutItsApp() {
        var all = LinkMarks()
        all.set(marks(#"[{"id":1,"bundle":"notes","state":"working","key":"q","choices":["Stop"]},{"id":9,"state":"needs"}]"#), client: 1)
        let one = window(1, "notes"), two = window(2, "notes")
        func state(_ window: DockWindow, open: Set<WindowNumber>) -> LinkMark.State? {
            all.mark(for: [window], badgeCarriers: [2], open: open)?.state
        }
        XCTAssertEqual(state(one, open: [1, 2]), .working)
        XCTAssertNil(state(two, open: [1, 2]), "it is about the other window")
        XCTAssertEqual(state(two, open: [2]), .working)
        XCTAssertEqual(all.callingApps(open: [1, 2]), [])
        XCTAssertEqual(all.callingApps(open: []), ["notes"], "the Stop stays; a mark without an app has nowhere to go")
    }

    func testLines() {
        var lines = LinkLines()
        XCTAssertEqual(lines.append(Data("one\ntw".utf8)), [Data("one".utf8)])
        XCTAssertEqual(lines.append(Data("o\n\n".utf8)), [Data("two".utf8), Data()])
        let full = Data(repeating: 0x61, count: LinkLines.limit)
        XCTAssertEqual(lines.append(full + Data("\n".utf8)), [full])
        XCTAssertEqual(lines.append(full), [])
        XCTAssertEqual(lines.append(full), [nil], "told once, as soon as it is too long")
        XCTAssertEqual(lines.append(full), [])
        XCTAssertEqual(lines.append(Data("rest\nnext\n".utf8)), [Data("next".utf8)])
    }

    func testWindowsReply() throws {
        let spaces = [SpaceInfo(id: 10, isFullScreen: false, desktopNumber: 1, display: "a", isShown: false),
                      SpaceInfo(id: 11, isFullScreen: false, desktopNumber: 2, display: "a", isShown: true),
                      SpaceInfo(id: 12, isFullScreen: true, desktopNumber: nil, display: "a", isShown: false)]
        let windows = [window(1, title: "A \"b\"\nc", spaces: [11]), window(2, onScreen: false, spaces: [10]),
                       window(3, onScreen: false, spaces: [12]), window(4, spaces: [10, 11]),
                       window(5, onScreen: false, minimized: true), window(6)]
        let line = LinkReply.windows(windows, spaces: spaces, focused: 1, privacy: .init()).line
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1, "one line, whatever a title holds")

        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        let list = try XCTUnwrap(reply["windows"] as? [[String: Any]])
        XCTAssertEqual(list[0] as NSDictionary, [
            "id": 1, "pid": 501, "app": "App", "bundle": "app", "title": "A \"b\"\nc", "desktop": 2,
            "fullScreen": false, "current": true, "minimized": false, "focused": true,
        ] as NSDictionary)
        XCTAssertEqual(list.map { $0["id"] as? Int }, [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(list.map { $0["desktop"] as? Int }, [2, 1, nil, 2, nil, nil])
        XCTAssertTrue(list[2]["desktop"] is NSNull, "null, not left out")
        XCTAssertEqual(list.map { $0["fullScreen"] as? Bool }, [false, false, true, false, false, false])
        XCTAssertEqual(list.map { $0["current"] as? Bool }, [true, false, false, true, false, true])
        XCTAssertEqual(list.map { $0["minimized"] as? Bool }, [false, false, false, false, true, false])
        XCTAssertEqual(list.map { $0["focused"] as? Bool }, [true, false, false, false, false, false])

        XCTAssertLessThan(LinkReply.windows([window(1, title: String(repeating: "é", count: 70_000))], spaces: [], focused: nil, privacy: .init()).line.count,
                          LinkLines.limit, "a long title does not make the line too long")

        // Followed windows have the same shape.
        func object(_ reply: LinkReply) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: reply.line) as? NSDictionary)
        }
        XCTAssertEqual(try object(.follows([windows[0]], spaces: spaces, focused: 1, privacy: .init())), ["ok": true, "follows": [list[0]]] as NSDictionary)
        XCTAssertEqual(try object(.follow(isOn: false, windows[1], spaces: spaces, focused: 1, privacy: .init())),
                       ["event": "follow", "on": false, "window": list[1]] as NSDictionary)
    }
}

/// `link-lines.jsonl` holds the real lines of the link. Gnomon and Open Skydive test their side against a
/// copy, so a change starts there. `next`: agreed, not built.
final class LinkLinesTests: XCTestCase {
    func testTheSharedLines() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "link-lines.jsonl")
        let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any], String($0))
        }
        XCTAssertGreaterThan(rows.count, 10)
        for row in rows where row["next"] == nil {
            let when = try XCTUnwrap(row["when"] as? String), line = try XCTUnwrap(row["line"] as? NSDictionary)
            if row["from"] as? String == "docklane" {
                XCTAssertTrue(Self.sent.contains(line), when)
                continue
            }
            XCTAssertTrue(Self.sent.contains(try XCTUnwrap(row["answer"] as? NSDictionary)), when)
            let request = try XCTUnwrap(LinkRequest(line: JSONSerialization.data(withJSONObject: line)), when)
            guard case .marks(let marks, _) = request else { continue }
            let raw = try XCTUnwrap(line["marks"] as? [NSDictionary])
            guard row["answer"] as? NSDictionary == ["ok": true] else { continue }
            XCTAssertEqual(marks.map(\.line), raw.map { $0["line"] as? String }, when)
            XCTAssertEqual(marks.map(\.question?.choices), raw.map { $0["choices"] as? [String] }, when)
        }
    }

    /// What Docklane says, by its own code.
    private static var sent: [NSDictionary] {
        let space = SpaceInfo(id: 11, isFullScreen: false, desktopNumber: 2, display: "a", isShown: true)
        let notes = window(12, "com.example.notes", app: "Notes", title: "Puzzle ideas", spaces: [11])
        let page = window(15, "com.example.browser", app: "Example Browser", title: "Secret", spaces: [11])
        let errors = ["not focused", "gone", "bad request", "not allowed", "wait for ready", "no request", "one at a time", "other certificate"].map(LinkReply.error)
        let replies: [LinkReply] = [.ready, .ok, .skipped(1), .follows([], spaces: [], focused: nil, privacy: .init()),
                                    .windows([], spaces: [], focused: nil, privacy: .init()), .windows([page], spaces: [space], focused: nil, privacy: .init(isPrivate: [15: true])),
                                    .windows([notes], spaces: [space], focused: 12, privacy: .init()), .answer(key: "q-1", choice: 1, text: "No"),
                                    .follow(isOn: true, notes, spaces: [space], focused: 12, privacy: .init())] + errors
        return replies.compactMap { try? JSONSerialization.jsonObject(with: $0.line) as? NSDictionary }
    }
}

/// A real socket in a temporary folder, with made-up windows behind it.
@MainActor
final class LinkServerTests: XCTestCase {
    private var path = ""
    private var marks = LinkMarks()
    private var servers: [LinkServer] = []

    override func setUp() async throws {
        path = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString.prefix(8)).sock").path(percentEncoded: false)
    }

    override func tearDown() async throws { unlink(path) }

    private func startServer(admits: @escaping @Sendable (LinkPeer) -> Bool = { _ in true }) -> Bool {
        let server = LinkServer(patience: 1, admits: admits) { [unowned self] request, client in
            switch request {
            case .windows: return .windows([window(1, title: "Notes")], spaces: [], focused: 1, privacy: .init())
            case .focus(1): return .ok
            case .focus(2): return .error("not focused")
            case .focus: return .error("gone")
            case .marks(let new, let skipped):
                marks.set(new, client: client)
                return skipped == 0 ? .ok : .skipped(skipped)
            case .follows: return .follows([], spaces: [], focused: nil, privacy: .init())
            }
        } closed: { [unowned self] in marks.set([], client: $0) }
        servers.append(server)
        return server.start(at: path)
    }

    /// A client that waited for the first line.
    private func connect() async throws -> Client {
        let client = try Client(path), first = await client.readLine()
        XCTAssertEqual(first, #"{"event":"ready","v":1}"#)
        return client
    }

    private func state(_ id: WindowNumber) -> LinkMark.State? { marks.mark(for: [window(id)], badgeCarriers: [])?.state }

    private func waitUntil(_ isDone: () -> Bool) async {
        for _ in 0..<500 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isDone())
    }

    func testEachOperationOnOneConnection() async throws {
        XCTAssertTrue(startServer())
        let client = try await connect()
        let windows = await client.ask(#"{"op":"windows"}"#)
        XCTAssertTrue(windows.contains(#""title":"Notes""#), windows)
        let answers = await [client.ask(#"{"op":"focus","id":1}"#), client.ask(#"{"op":"focus","id":2}"#), client.ask(#"{"op":"focus","id":3}"#)]
        XCTAssertEqual(answers, [#"{"ok":true}"#, #"{"error":"not focused","ok":false}"#, #"{"error":"gone","ok":false}"#])
        let marked = await client.ask(#"{"op":"marks","marks":[{"id":1,"state":"needs","line":"Save?"}]}"#)
        XCTAssertEqual(marked, #"{"ok":true}"#)
        XCTAssertEqual(state(1), .needs)
        client.close()
    }

    func testALineOfAnotherKindEndsTheConnectionWithNothingDone() async throws {
        XCTAssertTrue(startServer())
        for line in [#"{"op":"#, "12:00 started", "{}", String(repeating: "x", count: 200_000)] {
            let client = try await connect()
            let answer = await client.ask(line), rest = await client.readLine()
            XCTAssertEqual([answer, rest], [#"{"error":"no request","ok":false}"#, ""], String(line.prefix(20)))
            client.close()
        }
    }

    /// Also half a line behind a request: a log line of a program that shares the connection.
    func testMoreThanOneRequestAtATimeEndsTheConnectionWithNothingDone() async throws {
        XCTAssertTrue(startServer())
        let mark = #"{"op":"marks","marks":[{"id":1,"state":"needs"}]}"#
        for more in [mark + "\n", "12:00 sta", "{"] {
            let client = try await connect()
            client.sendNow(mark + "\n" + more, end: "")
            let answer = await client.readLine(), rest = await client.readLine()
            XCTAssertEqual([answer, rest], [#"{"error":"one at a time","ok":false}"#, ""], more)
            XCTAssertEqual(marks, LinkMarks())
            client.close()
        }
    }

    func testARequestOfANewerAppIsAnsweredAndTheConnectionGoesOn() async throws {
        XCTAssertTrue(startServer())
        let client = try await connect()
        _ = await client.ask(#"{"op":"marks","marks":[{"id":1,"state":"working"}]}"#)
        let newer = await client.ask(#"{"op":"later","id":1}"#)
        XCTAssertEqual(newer, #"{"error":"bad request","ok":false}"#)
        let good = await client.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(good, #"{"ok":true}"#)
        XCTAssertEqual(state(1), .working)
        client.close()
    }

    func testAClosedConnectionTakesOnlyItsMarksAlong() async throws {
        XCTAssertTrue(startServer())
        let first = try await connect(), second = try await connect()
        _ = await first.ask(#"{"op":"marks","marks":[{"id":1,"state":"needs"}]}"#)
        _ = await second.ask(#"{"op":"marks","marks":[{"id":2,"state":"done"}]}"#)
        XCTAssertEqual(state(1), .needs)
        first.close()
        await waitUntil { state(1) == nil }
        XCTAssertEqual(state(2), .done)
        second.close()
        await waitUntil { marks == LinkMarks() }
    }

    func testAClientThatDoesNotWaitHoldsUpNobody() async throws {
        XCTAssertTrue(startServer())
        let deaf = try await connect()
        _ = await deaf.ask(#"{"op":"marks","marks":[{"id":1,"state":"needs"}]}"#)
        XCTAssertEqual(state(1), .needs)
        await deaf.send(Array(repeating: #"{"op":"windows"}"#, count: 300).joined(separator: "\n"))
        let client = try await connect()
        let answer = await client.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(answer, #"{"ok":true}"#)
        await waitUntil { state(1) == nil }
        deaf.close()
        client.close()
    }

    func testFollowLinesGoOnlyToWhoAskedAndAfterTheAnswer() async throws {
        XCTAssertTrue(startServer())
        let follower = try await connect(), other = try await connect()
        _ = await other.ask(#"{"op":"marks","marks":[]}"#)
        servers[0].tellFollowers(.follow(isOn: true, window(8), spaces: [], focused: nil, privacy: .init()))
        let answer = await follower.ask(#"{"op":"follows"}"#)
        XCTAssertEqual(answer, #"{"follows":[],"ok":true}"#, "and not the change before it")
        servers[0].tellFollowers(.follow(isOn: true, window(9), spaces: [], focused: nil, privacy: .init()))
        servers[0].tellFollowers(.follow(isOn: false, window(9), spaces: [], focused: nil, privacy: .init()))
        let on = await follower.readLine(), off = await follower.readLine()
        XCTAssertTrue(on.contains(#""event":"follow""#) && on.contains(#""on":true"#) && on.contains(#""id":9"#), on)
        XCTAssertTrue(off.contains(#""on":false"#), off)
        // It still takes requests, and the other one got nothing in between.
        let answers = await [follower.ask(#"{"op":"focus","id":1}"#), other.ask(#"{"op":"focus","id":1}"#)]
        XCTAssertEqual(answers, [#"{"ok":true}"#, #"{"ok":true}"#])
        follower.close()
        other.close()
    }

    func testAnAnswerGoesOnlyToWhoAsked() async throws {
        XCTAssertTrue(startServer())
        let other = try await connect(), asker = try await connect()
        _ = await other.ask(#"{"op":"marks","marks":[{"id":2,"state":"needs","key":"q","choices":["Yes"]}]}"#)
        _ = await asker.ask(#"{"op":"marks","marks":[{"id":1,"state":"needs","key":"q","choices":["Yes","No"]}]}"#)
        let mark = try XCTUnwrap(marks.mark(for: [window(1)], badgeCarriers: []))
        servers[0].tell(try XCTUnwrap(marks.client(of: mark)), .answer(key: "q", choice: 1, text: "No"))
        let line = await asker.readLine()
        XCTAssertEqual(line, #"{"choice":1,"event":"answer","key":"q","text":"No"}"#)
        let next = await other.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(next, #"{"ok":true}"#, "and nothing before it")
        asker.close()
        other.close()
    }

    /// Its connection cannot be told to raise no signal any more: an answer would end the app.
    func testAClientThatIsGoneBeforeItIsLetIn() async throws {
        XCTAssertTrue(startServer())
        for _ in 0..<10 {
            // No pause for the main actor in between, so the server sees it only when it is closed.
            let client = try Client(path)
            client.sendNow(#"{"op":"windows"}"#)
            client.close()
        }
        let client = try await connect()
        let answer = await client.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(answer, #"{"ok":true}"#)
        client.close()
    }

    func testAFollowerThatDoesNotReadIsDroppedWithoutAWait() async throws {
        XCTAssertTrue(startServer())
        let deaf = try await connect(), good = try await connect()
        _ = await deaf.ask(#"{"op":"marks","marks":[{"id":1,"state":"needs"}]}"#)
        _ = await deaf.ask(#"{"op":"follows"}"#)
        _ = await good.ask(#"{"op":"follows"}"#)
        let start = ContinuousClock.now
        for id in 1...500 { servers[0].tellFollowers(.follow(isOn: true, window(WindowNumber(id)), spaces: [], focused: nil, privacy: .init())) }
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(200), "sending never waits for a reader")
        for id in 1...500 {
            let line = await good.readLine()
            XCTAssertTrue(line.contains(#""id":\#(id),"#), line)
        }
        // Never closed by its own side, yet its connection ends and takes the mark along.
        await waitUntil { state(1) == nil }
        let answer = await good.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(answer, #"{"ok":true}"#)
        deaf.close()
        good.close()
    }

    func testAStaleSocketIsReplacedAndOnlyForThisUser() async throws {
        let old = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertEqual(withAddress(path) { Darwin.bind(old, $0, $1) }, 0)
        close(old)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        XCTAssertTrue(startServer())
        let client = try await connect()
        let answer = await client.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(answer, #"{"ok":true}"#)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600)
        client.close()
    }

    func testASocketInUseAndOtherFilesStay() async throws {
        XCTAssertTrue(startServer())
        XCTAssertFalse(startServer())
        let client = try await connect()
        let answer = await client.ask(#"{"op":"focus","id":1}"#)
        XCTAssertEqual(answer, #"{"ok":true}"#)
        client.close()

        path += ".txt"
        try Data("mine".utf8).write(to: URL(filePath: path))
        XCTAssertFalse(startServer())
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "mine")
        unlink(path)
        path = String(repeating: "long", count: 40)
        XCTAssertFalse(startServer(), "no room for the path in a socket address")
    }
}

extension LinkServerTests {
    /// As it runs in the app: these tests are signed by nobody the link knows.
    func testAProgramThatIsNotAFriendGetsNothing() async throws {
        XCTAssertTrue(startServer(admits: \.isFriend))
        for request in [#"{"op":"windows"}"#, #"{"op":"marks","marks":[{"id":1,"state":"needs"}]}"#] {
            let client = try Client(path)
            let first = await client.ask(request), second = await client.readLine()
            XCTAssertEqual([first, second], [#"{"error":"not allowed","ok":false}"#, ""], request)
            client.close()
        }
        XCTAssertEqual(marks, LinkMarks())
    }

    /// The socket was let in with this program; `cat` gets hold of it and asks.
    func testAConnectionIsOnlyForTheProgramThatWasLetIn() async throws {
        XCTAssertTrue(startServer())
        let client = try await connect()
        _ = await client.ask(#"{"op":"marks","marks":[{"id":1,"state":"needs"}]}"#)
        XCTAssertEqual(marks.mark(for: [window(1)], badgeCarriers: [])?.state, .needs)
        let cat = Process(), input = Pipe()
        cat.executableURL = URL(filePath: "/bin/cat")
        cat.standardInput = input
        cat.standardOutput = client.handle
        try cat.run()
        input.fileHandleForWriting.write(Data("{\"op\":\"windows\"}\n".utf8))
        let answer = await client.readLine(), rest = await client.readLine()
        XCTAssertEqual([answer, rest], [#"{"error":"not allowed","ok":false}"#, ""])
        try input.fileHandleForWriting.close()
        cat.waitUntilExit()
        client.close()
    }
}

extension LinkServerTests {
    /// A shell asks, then becomes `nc`, which is let in, before Docklane looks who is there. The test
    /// reads what comes back.
    func testAProgramThatTurnsIntoAFriendGetsNothing() async throws {
        XCTAssertTrue(startServer { $0.fits(#"identifier "com.apple.nc" and anchor apple"#) })
        let client = try Client(path), other = path + "x"
        defer { unlink(other) }
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", #"echo '{"op":"windows"}' >&0; exec /usr/bin/nc -lU "$0""#, other]
        shell.standardInput = client.handle
        try holdMainActor(until: other) { try shell.run() }
        // Reading at once would show who really holds the connection.
        try await Task.sleep(for: .milliseconds(300))
        let answer = await client.readLine(), rest = await client.readLine()
        XCTAssertEqual([answer, rest], [#"{"error":"wait for ready","ok":false}"#, ""])
        shell.terminate()
        shell.waitUntilExit()
        client.close()
    }

    /// The server lets nobody in meanwhile. `file` appears when the shell has become `nc`.
    private func holdMainActor(until file: String, _ start: () throws -> Void) throws {
        try start()
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: file) { usleep(10_000) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file))
    }
}

extension LinkServerTests {
    /// By hand, with a signed client: LINK_HOME is its home folder, LINK_TEAM the team that signs and
    /// LINK_CERTIFICATE the SHA-1 of its certificate. The client
    /// may refuse this test, which is not Docklane; here only whether it is let in counts.
    func testASignedClientIsLetIn() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let home = environment["LINK_HOME"], let team = environment["LINK_TEAM"],
              let certificate = environment["LINK_CERTIFICATE"] else { throw XCTSkip("needs a signed client") }
        let folder = URL(filePath: home).appending(path: "Library/Application Support/Docklane")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        path = folder.appending(path: "link.sock").path(percentEncoded: false)
        let looks = OSAllocatedUnfairLock(initialState: [Bool]())
        XCTAssertTrue(startServer { peer in
            let isFriend = peer.isFriend(of: .init(team: team, certificate: certificate))
            // The real program, and a certificate that is not its own.
            let other = LinkPeer.Signer(team: team, certificate: String(certificate.reversed()))
            guard !peer.isFriend(of: other), peer.refusal(of: other) == "other certificate" else { return false }
            looks.withLock { $0.append(isFriend) }
            return isFriend
        })
        for _ in 0..<600 where looks.withLock(\.isEmpty) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(looks.withLock { $0.first }, true)
    }
}

final class LinkPeerTests: XCTestCase {
    /// `nc`, signed by Apple, is at the other end.
    func testAProgramIsKnownByItsSignature() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString.prefix(8)).sock").path(percentEncoded: false)
        defer { unlink(path) }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(listener) }
        XCTAssertEqual(withAddress(path) { Darwin.bind(listener, $0, $1) }, 0)
        XCTAssertEqual(listen(listener, 1), 0)
        let nc = Process(), input = Pipe()
        nc.executableURL = URL(filePath: "/usr/bin/nc")
        nc.arguments = ["-U", path]
        nc.standardInput = input
        try nc.run()
        let connection = accept(listener, nil, nil)
        defer { close(connection) }
        let peer = try XCTUnwrap(LinkPeer(of: connection))
        XCTAssertTrue(peer.fits(#"identifier "com.apple.nc" and anchor apple"#))
        // The same name and signer, and the exact certificate or another one.
        let certificate = try XCTUnwrap(peer.certificate), other = String(certificate.reversed())
        XCTAssertTrue(peer.fits(#"identifier "com.apple.nc" and anchor apple and certificate leaf = H"\#(certificate)""#))
        XCTAssertFalse(peer.fits(#"identifier "com.apple.nc" and anchor apple and certificate leaf = H"\#(other)""#))
        let signer = LinkPeer.Signer(team: "PUZZLEBOX1", certificate: certificate)
        XCTAssertTrue(LinkPeer.rule(for: "com.apple.nc", signer).hasSuffix(#" and certificate leaf = H"\#(certificate)""#))
        for rule in [#"identifier "dev.sundial-rust.runner" and anchor apple"#, LinkPeer.rule(for: "com.apple.nc", signer), "no rule", ""] {
            XCTAssertFalse(peer.fits(rule), rule)
        }
        XCTAssertFalse(peer.isFriend)
        XCTAssertEqual([peer.refusal, peer.refusal(of: signer)], ["not allowed", "not allowed"])
        XCTAssertEqual(peer.name, "\(nc.processIdentifier) com.apple.nc, no team")
        XCTAssertEqual(peer.status.map { $0 & 1 }, 1, "valid")
        XCTAssertEqual(LinkPeer(of: connection), peer)
        nc.terminate()
        nc.waitUntilExit()
        XCTAssertFalse(peer.fits(#"identifier "com.apple.nc" and anchor apple"#), "it is gone")
    }

    func testAConnectionToASocketWithAPathIsKnownFromBothEnds() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString.prefix(8)).sock").path(percentEncoded: false)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertEqual(withAddress(path) { Darwin.bind(listener, $0, $1) }, 0)
        XCTAssertEqual(listen(listener, 1), 0)
        let one = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertEqual(withAddress(path) { connect(one, $0, $1) }, 0)
        let other = accept(listener, nil, nil)
        // Its file may be gone already.
        unlink(path)
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        let pipe = Pipe(), internet = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertEqual([one, other].map(LinkPeer.isNamedConnection), [true, true])
        for file in pair + [pipe.fileHandleForReading.fileDescriptor, pipe.fileHandleForWriting.fileDescriptor, internet, -1] {
            XCTAssertFalse(LinkPeer.isNamedConnection(file))
        }
        ([one, other, listener, internet] + pair).forEach { close($0) }
    }

    func testOnlyAProgramClosedToOthersCounts() {
        XCTAssertTrue(LinkPeer.isClosed(0x2201_0001))
        for open: UInt32 in [0x2200_0001, 0x2201_0005, 0x3201_0001, 0x2201_0000, 0] {
            XCTAssertFalse(LinkPeer.isClosed(open), String(open, radix: 16))
        }
    }
}

private func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

/// The other end, with blocking calls off the main thread; gives up after 5 s.
private final class Client: Sendable {
    private let fd: Int32

    init(_ path: String) throws {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var patience = timeval(tv_sec: 5, tv_usec: 0), on: Int32 = 1
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(fd, SOL_SOCKET, option, &patience, socklen_t(MemoryLayout<timeval>.size))
        }
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard withAddress(path, { connect(fd, $0, $1) }) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    func close() { _ = Darwin.close(fd) }

    var handle: FileHandle { FileHandle(fileDescriptor: fd, closeOnDealloc: false) }

    nonisolated func send(_ line: String) async { sendNow(line) }

    func sendNow(_ line: String, end: String = "\n") {
        let bytes = Array((line + end).utf8)
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard count > 0 else { return }
            sent += count
        }
    }

    nonisolated func ask(_ line: String) async -> String {
        await send(line)
        return await readLine()
    }

    nonisolated func readLine() async -> String {
        var answer: [UInt8] = [], byte: UInt8 = 0
        while read(fd, &byte, 1) == 1, byte != UInt8(ascii: "\n") { answer.append(byte) }
        return String(decoding: answer, as: UTF8.self)
    }
}
