import Foundation

/// The local link: another app of the user (Gnomon) asks which windows there are, brings one to
/// the front, marks tiles and hears which windows the user follows. One JSON object per line each
/// way. Pure, unit tested; the socket is `LinkServer`.
///
///     {"op":"windows"}
///     {"op":"focus","id":1234}
///     {"op":"marks","marks":[{"id":1234,"state":"working","line":"Writes the draft","progress":0.4}]}
///     {"op":"follows"}
public enum LinkRequest: Equatable, Sendable {
    case windows
    case focus(WindowNumber)
    /// Replaces all marks of the connection.
    case marks([LinkMark])
    /// The windows the user follows, and from then on every change (`LinkReply.follow`).
    case follows

    private struct Body: Decodable {
        let op: String
        let id: WindowNumber?
        let marks: [LinkMark]?
    }

    /// Nil when the line is not a request.
    public init?(line: Data) {
        guard let body = try? JSONDecoder().decode(Body.self, from: line) else { return nil }
        switch (body.op, body.id, body.marks) {
        case ("windows", _, _): self = .windows
        case ("follows", _, _): self = .follows
        case ("focus", let id?, _): self = .focus(id)
        case ("marks", _, let marks?): self = .marks(marks)
        default: return nil
        }
    }
}

/// What a linked app says about a window, or about an app.
public struct LinkMark: Decodable, Equatable, Sendable {
    public enum State: String, Decodable, Sendable { case working, needs, done }

    public let id: WindowNumber?
    public let bundle: String?
    public let state: State
    /// One short line for the tile; nil when there is nothing to read.
    public let line: String?
    /// How much is done, 0 to 1.
    public let progress: Double?
    /// A guess of when it is done, in Unix milliseconds.
    public let endsMs: Int64?

    private enum CodingKeys: CodingKey { case id, bundle, state, line, progress, endsMs }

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

    /// The mark of a tile that stands for `windows`; the loudest when there are several. A mark for
    /// an app shows where its badge does (`badgeCarriers`).
    public func mark(for windows: [DockWindow], badgeCarriers: Set<WindowNumber>) -> LinkMark? {
        let marks = byClient.sorted { $0.key < $1.key }.flatMap(\.value).filter { mark in
            windows.contains { window in
                if let id = mark.id { return id == window.id }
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

/// A line to the other app.
public enum LinkReply: Sendable {
    case ok
    /// `windows` in the order they are listed.
    case windows([DockWindow], spaces: [SpaceInfo], focused: WindowNumber?)
    case follows([DockWindow], spaces: [SpaceInfo], focused: WindowNumber?)
    /// Not an answer: the user follows `window`, or no longer does (`isOn`).
    case follow(isOn: Bool, DockWindow, spaces: [SpaceInfo], focused: WindowNumber?)
    case error(String)

    /// The JSON object with its line end.
    public var line: Data {
        var body: [String: Any] = ["ok": true]
        switch self {
        case .ok: break
        case .error(let reason): body = ["ok": false, "error": reason]
        case .windows(let windows, let spaces, let focused):
            body["windows"] = windows.map { Self.describe($0, spaces: spaces, isFocused: $0.id == focused) }
        case .follows(let windows, let spaces, let focused):
            body["follows"] = windows.map { Self.describe($0, spaces: spaces, isFocused: $0.id == focused) }
        case .follow(let isOn, let window, let spaces, let focused):
            body = ["event": "follow", "on": isOn,
                    "window": Self.describe(window, spaces: spaces, isFocused: window.id == focused)]
        }
        let json = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return (json ?? Data(#"{"ok":false,"error":"no answer"}"#.utf8)) + Data("\n".utf8)
    }

    private static func describe(_ window: DockWindow, spaces: [SpaceInfo], isFocused: Bool) -> [String: Any] {
        // `window.space` has no number for a desktop that shows now. A window on all desktops counts
        // as on the one that shows.
        let its = spaces.filter { window.spaceIDs.contains($0.id) }
        let space = its.first(where: \.isShown) ?? its.first
        return [
            "id": window.id, "pid": window.pid, "app": window.appName, "bundle": window.bundleID, "title": window.title,
            "desktop": space?.desktopNumber as Any? ?? NSNull(),
            "fullScreen": space?.isFullScreen ?? false,
            "current": space?.isShown ?? window.isOnScreen,
            "minimized": window.isMinimized,
            "focused": isFocused,
        ]
    }
}
