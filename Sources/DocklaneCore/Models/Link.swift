import Foundation

/// The local link: another app of the user (Gnomon) asks which windows there are, brings one to
/// the front, marks tiles, hears which windows the user follows and what the user answers on a
/// tile. One JSON object per line each
/// way. Pure, unit tested; the socket is `LinkServer`.
///
///     {"op":"windows"}
///     {"op":"focus","id":1234}
///     {"op":"marks","marks":[{"id":1234,"state":"working","line":"Writes the draft","progress":0.4}]}
///     {"op":"marks","marks":[{"id":1234,"state":"needs","line":"Keep it?","key":"q-81","choices":["Yes","No"]}]}
///     {"op":"follows"}
public enum LinkRequest: Equatable, Sendable {
    case windows
    case focus(WindowNumber)
    /// Replaces all marks of the connection. Those that cannot be read are left out (`skipped`), the others count.
    case marks([LinkMark], skipped: Int = 0)
    /// The windows the user follows, and from then on every change (`LinkReply.follow`).
    case follows

    private struct Body: Decodable {
        let op: String
        let id: WindowNumber?
        let marks: [Lenient<LinkMark>]?
    }

    /// Whether the line has the form of a request, also of one that only a newer app knows.
    public static func isForm(_ line: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: line)) as? [String: Any])?["op"] is String
    }

    /// Nil when the line is not a request.
    public init?(line: Data) {
        guard let body = try? JSONDecoder().decode(Body.self, from: line) else { return nil }
        switch (body.op, body.id, body.marks) {
        case ("windows", _, _): self = .windows
        case ("follows", _, _): self = .follows
        case ("focus", let id?, _): self = .focus(id)
        case ("marks", _, let marks?): 
            let readable = marks.compactMap(\.value)
            self = .marks(readable, skipped: marks.count - readable.count)
        default: return nil
        }
    }
}

/// What a linked app says about a window, or about an app.
public struct LinkMark: Decodable, Equatable, Sendable {
    /// `watched`: the other app knows what goes on there, and there is nothing to tell. Shows nothing.
    public enum State: String, Decodable, Sendable { case working, needs, done, watched }

    /// What the user can answer on the tile. `key` tells the other app which question it was.
    public struct Question: Equatable, Sendable {
        public let key: String
        public let choices: [String]

        /// Nil when it is not a question a tile can show: nothing is cut, so the user never
        /// answers half of it.
        init?(key: String?, choices: [String]?) {
            guard let key, let choices, (1...100).contains(key.count), (1...4).contains(choices.count),
                  choices.allSatisfy({ (1...48).contains($0.count) && !$0.contains(where: \.isNewline)
                      && !$0.allSatisfy(\.isWhitespace) }) else { return nil }
            self.key = key
            self.choices = choices
        }
    }

    /// The window it is about. When there is none with this number (any more), it is about `bundle`.
    public let id: WindowNumber?
    public let bundle: String?
    public let state: State
    /// One short line for the tile; nil when there is nothing to read.
    public let line: String?
    /// How much is done, 0 to 1.
    public let progress: Double?
    /// A guess of when it is done, in Unix milliseconds.
    public let endsMs: Int64?
    public let question: Question?
    /// The other app shows this question on the screen itself now: the user is asked once. Only for `needs`.
    public let isQuiet: Bool
    /// The work waits, because the user has the mouse or the keyboard. Only for `working`.
    public let isPaused: Bool

    /// Whether its tile calls the user.
    public var calls: Bool { (state == .needs || state == .done) && !isQuiet }

    /// Whether a task goes on there, also while it waits for an answer that is given elsewhere.
    public var isTask: Bool { state == .working || isQuiet }

    /// Whether its window must stay where it is: the other app clicks in it, and the user can stop that, on the
    /// tile or in the other app.
    public var holdsWindow: Bool { isQuiet || state == .working && question != nil }

    private enum CodingKeys: CodingKey { case id, bundle, state, line, progress, endsMs, key, choices, quiet, paused }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(WindowNumber.self, forKey: .id)
        bundle = try values.decodeIfPresent(String.self, forKey: .bundle)
        state = try values.decode(State.self, forKey: .state)
        let text = try values.decodeIfPresent(String.self, forKey: .line)?
            .split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(200)
        line = text.flatMap { $0.isEmpty ? nil : String($0) }
        // Extras: one that makes no sense is left out, the mark stays.
        progress = (try? values.decode(Double.self, forKey: .progress)).flatMap { (0...1).contains($0) ? $0 : nil }
        endsMs = (try? values.decode(Int64.self, forKey: .endsMs)).flatMap { $0 > 0 ? $0 : nil }
        question = Question(key: try? values.decode(String.self, forKey: .key),
                            choices: try? values.decode([String].self, forKey: .choices))
        isQuiet = state == .needs && (try? values.decode(Bool.self, forKey: .quiet)) == true
        isPaused = state == .working && (try? values.decode(Bool.self, forKey: .paused)) == true
        if id == nil && bundle == nil {
            throw DecodingError.valueNotFound(WindowNumber.self, .init(codingPath: values.codingPath, debugDescription: "no id or bundle"))
        }
    }
}

/// The marks of every open connection.
public struct LinkMarks: Equatable, Sendable {
    private var byClient: [Int: [LinkMark]] = [:]

    public init() {}

    public mutating func set(_ marks: [LinkMark], client: Int) { byClient[client] = marks.isEmpty ? nil : marks }

    public func contains(_ mark: LinkMark) -> Bool { byClient.values.contains { $0.contains(mark) } }

    /// The apps that show a question on the screen themselves now. Nothing of Docklane may come over it.
    public var appsThatAsk: Set<String> { Set(byClient.values.joined().filter { $0.isQuiet && $0.id == nil }.compactMap(\.bundle)) }

    /// Bundle ids of the apps, not windows, with something the user must see: it calls, or can be
    /// stopped. `open`: the windows there are; nil when all are.
    public func callingApps(open: Set<WindowNumber>? = nil) -> Set<String> {
        Set(byClient.values.joined().filter { mark in
            !Self.isAboutWindow(mark, open) && (mark.calls || mark.state == .working && mark.question != nil)
        }.compactMap(\.bundle))
    }

    /// Whether a linked app says itself when there is news of `window`, so nobody has to guess: a mark of the
    /// window, or, with `orApp`, one that watches its whole app.
    public func knows(_ window: DockWindow, orApp: Bool, open: Set<WindowNumber>? = nil) -> Bool {
        byClient.values.joined().contains { mark in
            Self.isAboutWindow(mark, open) ? mark.id == window.id : orApp && mark.state == .watched && mark.bundle == window.bundleID
        }
    }

    private static func isAboutWindow(_ mark: LinkMark, _ open: Set<WindowNumber>?) -> Bool {
        mark.id.map { open?.contains($0) ?? true } ?? false
    }

    /// The connection that set `mark`.
    public func client(of mark: LinkMark) -> Int? { byClient.keys.sorted().first { byClient[$0]?.contains(mark) == true } }

    /// Whether `client` still asks the question with this key.
    public func asks(_ key: String, client: Int) -> Bool { byClient[client]?.contains { $0.question?.key == key } == true }

    /// The mark of a tile that stands for `windows`; the loudest when there are several. A mark for
    /// an app shows where its badge does (`badgeCarriers`). `open` as for `callingApps`.
    public func mark(for windows: [DockWindow], badgeCarriers: Set<WindowNumber>, open: Set<WindowNumber>? = nil) -> LinkMark? {
        let marks = byClient.sorted { $0.key < $1.key }.flatMap(\.value).filter { mark in
            windows.contains { window in
                if Self.isAboutWindow(mark, open) { return mark.id == window.id }
                return mark.bundle == window.bundleID && badgeCarriers.contains(window.id)
            }
        }
        return [LinkMark.State.needs, .done, .working].lazy.compactMap { state in marks.first { $0.state == state } }.first
    }
}

/// Cuts the bytes of a connection into lines. A line over the limit comes out once, as nil, and is
/// not kept.
public struct LinkLines: Sendable {
    public static let limit = 64 * 1024
    private var line = Data()
    private var isTooLong = false

    /// Whether a part of a line is waiting for its end.
    public var hasRest: Bool { isTooLong || !line.isEmpty }

    public init() {}

    public mutating func append(_ bytes: some Sequence<UInt8>) -> [Data?] {
        var lines: [Data?] = []
        for byte in bytes {
            if byte == UInt8(ascii: "\n") {
                if !isTooLong { lines.append(line) }
                line = Data()
                isTooLong = false
            } else if !isTooLong {
                line.append(byte)
                guard line.count > Self.limit else { continue }
                lines.append(nil)
                line = Data()
                isTooLong = true
            }
        }
        return lines
    }
}

/// Which windows keep their title to themselves on the link.
public struct LinkPrivacy: Sendable {
    /// For windows of browsers, as far as it is known.
    public let isPrivate: [WindowNumber: Bool]
    /// The apps whose pictures and words the user hides, with or without a window: their names by bundle id, an
    /// empty one when the app is not on this Mac.
    public let blurred: [String: String]
    /// See `BrowserPrivacy.webApps`.
    let webApps: Set<String>

    public init(isPrivate: [WindowNumber: Bool] = [:], blurred: [String: String] = [:], webApps: Set<String> = []) {
        self.isPrivate = isPrivate
        self.blurred = blurred
        self.webApps = webApps
    }

    /// A browser window nobody can be sure of counts as private: its title is only the page's and does not say so.
    func hidesTitle(of window: DockWindow) -> Bool {
        blurred[window.bundleID] != nil || isPrivate[window.id]
            ?? (BrowserPrivacy.isBrowser(window.appName) || webApps.contains(window.bundleID))
    }

    /// Numbers only, for the log: each browser with its windows, those told without a title, and those that are
    /// normal for sure.
    public func count(of browsers: [DockWindow]) -> String {
        Dictionary(grouping: browsers, by: \.appName).sorted { $0.key < $1.key }.map { app, windows in
            "\(app) \(windows.count) (no title \(windows.count(where: hidesTitle)), private false \(windows.count { isPrivate[$0.id] == false }))"
        }.joined(separator: ", ")
    }
}

/// A line to the other app.
public enum LinkReply: Sendable {
    /// The first line of a connection. What is sent before it is not read, and ends the connection.
    case ready
    case ok
    /// Done, but this many marks could not be read.
    case skipped(Int)
    /// `windows` in the order they are listed.
    case windows([DockWindow], spaces: [SpaceInfo], focused: WindowNumber?, privacy: LinkPrivacy)
    case follows([DockWindow], spaces: [SpaceInfo], focused: WindowNumber?, privacy: LinkPrivacy)
    /// Not an answer: the user follows `window`, or no longer does (`isOn`).
    case follow(isOn: Bool, DockWindow, spaces: [SpaceInfo], focused: WindowNumber?, privacy: LinkPrivacy)
    /// Not an answer to a request: the user clicked a choice (counted from 0) of the question `key`.
    case answer(key: String, choice: Int, text: String)
    case error(String)

    /// The JSON object with its line end.
    public var line: Data {
        var body: [String: Any] = ["ok": true]
        switch self {
        case .ready: body = ["event": "ready", "v": 1]
        case .ok: break
        case .skipped(let count): body["skipped"] = count
        case .error(let reason): body = ["ok": false, "error": reason]
        case .windows(let windows, let spaces, let focused, let privacy):
            body["blurred"] = privacy.blurred
            body["windows"] = windows.map { Self.describe($0, spaces: spaces, isFocused: $0.id == focused, privacy: privacy) }
        case .follows(let windows, let spaces, let focused, let privacy):
            body["follows"] = windows.map { Self.describe($0, spaces: spaces, isFocused: $0.id == focused, privacy: privacy) }
        case .answer(let key, let choice, let text):
            body = ["event": "answer", "key": key, "choice": choice, "text": text]
        case .follow(let isOn, let window, let spaces, let focused, let privacy):
            body = ["event": "follow", "on": isOn,
                    "window": Self.describe(window, spaces: spaces, isFocused: window.id == focused, privacy: privacy)]
        }
        let json = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return (json ?? Data(#"{"ok":false,"error":"no answer"}"#.utf8)) + Data("\n".utf8)
    }

    private static func describe(_ window: DockWindow, spaces: [SpaceInfo], isFocused: Bool, privacy: LinkPrivacy) -> [String: Any] {
        // `window.space` has no number for a desktop that shows now. A window on all desktops counts
        // as on the one that shows.
        let its = spaces.filter { window.spaceIDs.contains($0.id) }
        let space = its.first(where: \.isShown) ?? its.first
        var body: [String: Any] = [
            "id": window.id, "pid": window.pid, "app": window.appName, "bundle": window.bundleID,
            "title": privacy.hidesTitle(of: window) ? "" : String(window.title.prefix(500)),
            "desktop": space?.desktopNumber as Any? ?? NSNull(),
            "fullScreen": space?.isFullScreen ?? false,
            "current": space?.isShown ?? window.isOnScreen,
            "minimized": window.isMinimized,
            "focused": isFocused,
        ]
        body["private"] = privacy.isPrivate[window.id]
        return body
    }
}
