import AppKit
import DocklaneCore
import Observation
import os

let linkLog = Logger(subsystem: "io.github.mertdurukan.docklane", category: "link")
/// Why tiles call, and what came of it. Never which window or app.
let callLog = Logger(subsystem: "io.github.mertdurukan.docklane", category: "calls")

/// Connects the link (see `LinkRequest`) to the window list. Off unless the user default
/// `gnomonLink` is set; read once, at start.
@MainActor
@Observable
final class GnomonLink {
    static let shared = GnomonLink()

    private var marks = LinkMarks() {
        didSet {
            read.removeAll { !marks.contains($0) }
            seen.removeAll { !marks.contains($0) }
            if isAskedElsewhere {
                ReturnCard.shared.hide()
                PeekController.shared.hide()
            }
            answers.removeAll { !marks.asks($0.key, client: $0.client) }
            if let focused = WindowEngine.shared.focusedWindow { opened(focused, isNew: false) }
        }
    }
    /// "Done" marks of windows the user opened since: they have nothing more to say.
    private var read: [LinkMark] = []
    /// "Needs" marks of windows the user opened since: they stay to be read, and call no more.
    private var seen: [LinkMark] = []
    /// What the user answered, for as long as the question is asked.
    private var answers: [(client: Int, key: String, choice: Int)] = []
    @ObservationIgnored private lazy var server = LinkServer { [unowned self] in
        await answer($0, client: $1)
    } closed: { [unowned self] in
        marks.set([], client: $0)
    }

    private init() {}

    func start() {
        guard UserDefaults.standard.bool(forKey: "gnomonLink") else { return }
        let folder = URL.applicationSupportDirectory.appending(path: "Docklane")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let path = folder.appending(path: "link.sock").path(percentEncoded: false)
        Task {
            // After "Restart Docklane" the old one still has the link for a moment.
            while !server.start(at: path) { try? await Task.sleep(for: .seconds(5)) }
        }
    }

    /// What a linked app says about the tile of `windows`, see `LinkMarks`.
    func mark(for windows: [DockWindow], badgeCarriers: Set<WindowNumber>) -> LinkMark? {
        let mark = marks.mark(for: windows, badgeCarriers: badgeCarriers, open: openWindows)
        return mark.flatMap { read.contains($0) ? nil : $0 }
    }

    func hasSeen(_ mark: LinkMark) -> Bool { seen.contains(mark) }

    /// See `LinkMarks.knows`.
    func knows(_ window: DockWindow, orApp: Bool) -> Bool { marks.knows(window, orApp: orApp, open: openWindows) }

    /// Which windows of browsers are private. Asked only while they show: on another desktop the question
    /// is slow, and a window never changes from one to the other.
    @ObservationIgnored private var privacy: [WindowNumber: Bool] = [:]

    /// The last count in the log.
    @ObservationIgnored private var browserCount = ""

    func learnPrivacy() -> LinkPrivacy {
        let browsers = WindowEngine.shared.windows.filter { BrowserPrivacy.isBrowser($0.appName) }
        privacy = privacy.filter { known in browsers.contains { $0.id == known.key } }
        for window in browsers where window.isOnScreen {
            let title = AccessibilityInspector.element(for: window.id, pid: window.pid).flatMap { AccessibilityInspector.string($0, kAXTitleAttribute) }
            if let isPrivate = BrowserPrivacy.isPrivate(window, voiceOverTitle: title) { privacy[window.id] = isPrivate }
        }
        let result = LinkPrivacy(isPrivate: privacy,
                           blurred: Dictionary(AppSettings.shared.privateApps.map { ($0, PinnedApp(bundleID: $0)?.name ?? "") },
                                               uniquingKeysWith: { first, _ in first }),
                           webApps: BrowserPrivacy.webApps)
        let count = result.count(of: browsers)
        if count != browserCount {
            browserCount = count
            linkLog.notice("browsers: \(count, privacy: .public)")
        }
        return result
    }

    var isAskedElsewhere: Bool { !marks.appsThatAsk.isEmpty }

    /// Where a linked app is at work on the screen now, and where it asks.
    func workFrames() -> [CGRect] {
        WindowEngine.shared.windows.filter { $0.isOnScreen && mark(for: [$0], badgeCarriers: [])?.isTask == true }
            .map(WindowActions.cocoaFrame(of:)) + questionFrames()
    }

    private func questionFrames() -> [CGRect] {
        let apps = marks.appsThatAsk.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
        guard !apps.isEmpty, let height = NSScreen.screens.first?.frame.height else { return [] }
        return WindowCatalog.shown(by: Set(apps.map(\.processIdentifier)), on: NSScreen.screens.map(\.frame.size))
            .map { CGRect(x: $0.minX, y: height - $0.maxY, width: $0.width, height: $0.height) }
    }

    private var openWindows: Set<WindowNumber> { Set(WindowEngine.shared.windows.map(\.id)) }

    /// Stand-ins for apps that call but own none of `windows` (Gnomon lives in the menu bar), so what
    /// they ask has a tile too.
    func callers(without windows: [DockWindow]) -> [DockWindow] {
        let apps = marks.callingApps(open: openWindows).sorted().compactMap { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first.map {
                WindowlessApps.App(pid: $0.processIdentifier, bundleID: bundleID, name: $0.localizedName ?? bundleID)
            }
        }
        return WindowlessApps.standIns(apps: apps, windows: windows, recentPIDs: []).filter { mark(for: [$0], badgeCarriers: [$0.id]) != nil }
    }

    /// The user opened the app itself: what is done has nothing more to say.
    func openedApp(_ mark: LinkMark?) {
        guard let mark else { return }
        if mark.state == .done { read.append(mark) } else if mark.state == .needs { seen.append(mark) }
    }

    /// The choice the user made for the question of `mark`; nil while it is open.
    func answered(_ mark: LinkMark) -> Int? {
        guard let key = mark.question?.key, let client = marks.client(of: mark) else { return nil }
        return answers.first { $0.client == client && $0.key == key }?.choice
    }

    /// Tells the app that asked, and only that one. Once per question: what comes of it, it says itself.
    func choose(_ choice: Int, of mark: LinkMark) {
        guard let question = mark.question, question.choices.indices.contains(choice), answered(mark) == nil,
              let client = marks.client(of: mark) else { return }
        answers.append((client, question.key, choice))
        linkLog.notice("the user clicked choice \(choice, privacy: .public) of a \(mark.state.rawValue, privacy: .public) mark")
        server.tell(client, .answer(key: question.key, choice: choice, text: question.choices[choice]))
    }

    /// The user looks at `window`: what is done there needs no call, and no follow, any more. `isNew`: they
    /// came to it just now, so they saw also what it asks. What it asks later may be missed.
    func opened(_ window: WindowNumber, isNew: Bool = true) {
        let engine = WindowEngine.shared
        guard let window = engine.windows.first(where: { $0.id == window }),
              let mark = mark(for: [window], badgeCarriers: [window.id]), mark.calls else { return }
        if isNew { callLog.notice("opened: \(mark.state.rawValue, privacy: .public)") }
        guard mark.state == .done else {
            if isNew && !seen.contains(mark) { seen.append(mark) }
            return
        }
        read.append(mark)
        if engine.follows[window.id] != nil { engine.toggleFollow(window) }
    }

    /// Tells the connections that asked for it that the user follows `window`, or no longer does
    /// (then also when it closed: `window` as it was last seen).
    func followChanged(_ window: DockWindow, isOn: Bool) {
        let engine = WindowEngine.shared
        server.tellFollowers(.follow(isOn: isOn, window, spaces: engine.spaces, focused: engine.focusedWindow, privacy: learnPrivacy()))
    }

    private func answer(_ request: LinkRequest, client: Int) async -> LinkReply {
        let engine = WindowEngine.shared
        switch request {
        case .windows:
            engine.refresh()
            return .windows(engine.windowsByRecency(), spaces: engine.spaces, focused: engine.focusedWindow, privacy: learnPrivacy())
        case .focus(let id):
            return await focus(id)
        case .marks(let new, let skipped):
            marks.set(new, client: client)
            // Never the words of a mark, nor the app it is about.
            let open = openWindows
            let places = new.map { "\($0.state.rawValue)\($0.isQuiet ? " (quiet)" : $0.isPaused ? " (paused)" : "") on \($0.id.map { open.contains($0) ? "a window" : "a window that is gone" } ?? "an app")" }
            linkLog.notice("marks: \(places.isEmpty ? "none" : places.joined(separator: ", "), privacy: .public)")
            return skipped == 0 ? .ok : .skipped(skipped)
        case .follows:
            engine.refresh()
            return .follows(engine.windows.filter { engine.follows[$0.id] != nil }, spaces: engine.spaces, focused: engine.focusedWindow,
                            privacy: learnPrivacy())
        }
    }

    /// No click stands behind this request, so macOS may ignore it: only what the focus did counts.
    private func focus(_ id: WindowNumber) async -> LinkReply {
        // Room for one more look, so the answer comes within 1.5 s.
        let deadline = ContinuousClock.now + .milliseconds(1350)
        WindowEngine.shared.refresh()
        guard let window = WindowEngine.shared.windows.first(where: { $0.id == id }) else { return .error("gone") }
        if WindowFocuser.isInUse(window) { return .ok }
        guard WindowFocuser.focus(window) else { return .error("gone") }
        // The focuser looks again after 300 ms and may move the focus once more.
        try? await Task.sleep(for: .milliseconds(350))
        while true {
            if WindowFocuser.isInUse(window) { return .ok }
            guard ContinuousClock.now < deadline else { return .error("not focused") }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

/// A Unix socket that takes one request per line and answers each with a line, in order.
///
/// Every connection has its own thread with plain blocking calls: a client that sends without
/// reading waits for itself, and never holds up Docklane.
@MainActor
final class LinkServer {
    typealias Answer = @MainActor (_ request: LinkRequest, _ client: Int) async -> LinkReply

    private static let maximumClients = 16

    private let patience: TimeInterval
    private let admits: @Sendable (LinkPeer) -> Bool
    private let answer: Answer
    private let closed: @MainActor (_ client: Int) -> Void
    private var listener: DispatchSourceRead?
    private var openClients = 0
    private var lastClient = 0
    /// Connections that sent `follows`.
    private var followers: Set<Int> = []
    private var outlets: [Int: LinkOutlet] = [:]

    /// `patience`: how long a client may leave a line unread before it is let go.
    /// `admits`: whether a program may use the link.
    /// `closed`: the connection of `client` ended, after its last answer.
    init(patience: TimeInterval = 5, admits: @escaping @Sendable (LinkPeer) -> Bool = \.isFriend, answer: @escaping Answer, closed: @escaping @MainActor (_ client: Int) -> Void) {
        self.patience = patience
        self.admits = admits
        self.answer = answer
        self.closed = closed
    }

    /// Returns false when the socket could not be made, or another Docklane answers on it.
    @discardableResult
    func start(at path: String) -> Bool {
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        let isAnswered = Self.withAddress(path) { connect(probe, $0, $1) } == 0
        let refusal = errno
        close(probe)
        guard !isAnswered else {
            linkLog.notice("another Docklane has the link")
            return false
        }
        // A socket file nobody listens on is left from an earlier run. Any other file stays.
        if refusal == ECONNREFUSED { unlink(path) }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        // Closed to other users before the first connection can come in.
        guard fd >= 0, Self.withAddress(path, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0, listen(fd, 16) == 0 else {
            linkLog.error("no link, error \(errno, privacy: .public)")
            close(fd)
            return false
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.accept(from: fd) } }
        source.setCancelHandler { close(fd) }
        source.resume()
        listener = source
        return true
    }

    /// Never waits: every connection sends on its own queue.
    func tellFollowers(_ line: LinkReply) {
        for client in followers { tell(client, line) }
    }

    func tell(_ client: Int, _ line: LinkReply) { outlets[client]?.put(line) }

    private func accept(from listener: Int32) {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        guard openClients < Self.maximumClients else {
            close(fd)
            return
        }
        // Blocking, unlike the listener it comes from. Writing to a client that is gone is an error
        // and not a signal that ends Docklane.
        _ = fcntl(fd, F_SETFL, 0)
        var on: Int32 = 1
        var limit = timeval(tv_sec: Int(patience), tv_usec: Int32(patience.truncatingRemainder(dividingBy: 1) * 1_000_000))
        // It fails when the client is gone already; the answer would then end Docklane.
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            close(fd)
            return
        }
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        openClients += 1
        lastClient += 1
        let client = lastClient, outlet = LinkOutlet(fd)
        outlets[client] = outlet
        Thread.detachNewThread {
            self.serve(fd, client: client, outlet: outlet)
            Task { @MainActor in
                self.openClients -= 1
                self.followers.remove(client)
                self.outlets[client] = nil
                outlet.close()
                self.closed(client)
            }
        }
    }

    /// Until the client is gone, or another program than the one let in uses its connection.
    private nonisolated func serve(_ fd: Int32, client: Int, outlet: LinkOutlet) {
        guard let peer = LinkPeer(of: fd) else { return refuse(fd, outlet) }
        guard admits(peer) else { return refuse(fd, outlet, peer.refusal) }
        // What is here already may come from another program that has since turned into this one.
        guard !Self.isWaiting(fd) else { return refuse(fd, outlet, "wait for ready") }
        // Not `info`: macOS drops that after minutes.
        linkLog.notice("a program was let in: \(peer.name, privacy: .public)")
        outlet.put(.ready)
        var lines = LinkLines()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            guard LinkPeer(of: fd) == peer else { return refuse(fd, outlet) }
            let new = lines.append(buffer[..<count])
            // Two programs can share a connection, and what a friend prints then vouches for the line of the
            // other. A friend that knows it is on the link sends one request and waits for the answer. Looked
            // at after the peer: what comes in later cannot have vouched.
            guard new.allSatisfy({ $0.map(LinkRequest.isForm) ?? false }) else { return refuse(fd, outlet, "no request") }
            guard new.isEmpty || new.count == 1 && !lines.hasRest && !Self.isWaiting(fd) else { return refuse(fd, outlet, "one at a time") }
            for line in new {
                if let request = line.flatMap(LinkRequest.init(line:)) {
                    respond(to: request, client: client, outlet: outlet)
                } else {
                    outlet.put(.error("bad request"))
                }
                guard outlet.drain() else { return }
            }
        }
    }

    /// Whether something came in that was not read yet.
    private nonisolated static func isWaiting(_ fd: Int32) -> Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT) > 0
    }

    private nonisolated func refuse(_ fd: Int32, _ outlet: LinkOutlet, _ reason: String = "not allowed") {
        let name = LinkPeer(of: fd)?.name ?? "gone"
        linkLog.notice("a program was refused: \(reason, privacy: .public), \(name, privacy: .public)")
        outlet.put(.error(reason))
        _ = outlet.drain()
    }

    /// Answers on the main actor while this (connection) thread waits.
    private nonisolated func respond(to request: LinkRequest, client: Int, outlet: LinkOutlet) {
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let reply = await answer(request, client)
            // Together with the answer: no change after it is missed, and none goes out before it.
            if request == .follows { followers.insert(client) }
            outlet.put(reply)
            done.signal()
        }
        done.wait()
    }

    /// Nil when the path is too long for a socket.
    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}

/// The sending side of a connection: lines leave one by one, in the order they were put in. A
/// client that is gone or does not read is cut off, which ends its thread too.
private final class LinkOutlet: @unchecked Sendable {
    private let fd: Int32
    private let queue = DispatchQueue(label: "io.github.mertdurukan.docklane.link")
    /// Only used on `queue`.
    private var isOpen = true

    init(_ fd: Int32) { self.fd = fd }

    func put(_ line: LinkReply) {
        queue.async { [self] in
            guard isOpen, !send(line.line) else { return }
            isOpen = false
            shutdown(fd, SHUT_RDWR)
        }
    }

    /// Waits until everything is sent; false when the client was cut off.
    func drain() -> Bool { queue.sync { isOpen } }

    /// After the last `put`: a closed number may soon belong to another connection.
    func close() { queue.async { [fd] in _ = Darwin.close(fd) } }

    private func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }
}
