import DocklaneCore
import Foundation
import os

private let linkLog = Logger(subsystem: "io.github.mertdurukan.docklane", category: "link")

/// Connects the link (see `LinkRequest`) to the window list. Off unless the user default
/// `gnomonLink` is set; read once, at start.
@MainActor
enum GnomonLink {
    private static let server = LinkServer(answer: answer) { WindowEngine.shared.linkMarks.set([], client: $0) }

    static func start() {
        guard UserDefaults.standard.bool(forKey: "gnomonLink") else { return }
        let folder = URL.applicationSupportDirectory.appending(path: "Docklane")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        server.start(at: folder.appending(path: "link.sock").path(percentEncoded: false))
    }

    private static func answer(_ request: LinkRequest, client: Int) async -> LinkReply {
        let engine = WindowEngine.shared
        switch request {
        case .windows:
            engine.refresh()
            return .windows(engine.windowsByRecency(), spaces: engine.spaces, focused: engine.focusedWindow)
        case .focus(let id):
            return await focus(id)
        case .marks(let marks):
            engine.linkMarks.set(marks, client: client)
            return .ok
        }
    }

    /// No click stands behind this request, so macOS may ignore it: only what the focus did counts.
    private static func focus(_ id: WindowNumber) async -> LinkReply {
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

    private let answer: Answer
    private let closed: @MainActor (_ client: Int) -> Void
    private var listener: DispatchSourceRead?
    private var openClients = 0
    private var lastClient = 0

    /// `closed`: the connection of `client` ended, after its last answer.
    init(answer: @escaping Answer, closed: @escaping @MainActor (_ client: Int) -> Void) {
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

    private func accept(from listener: Int32) {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        guard openClients < Self.maximumClients else {
            close(fd)
            return
        }
        // Blocking, unlike the listener it comes from. Writing to a client that is gone is an error
        // and not a signal that ends Docklane; one that does not read for 5 s is let go.
        _ = fcntl(fd, F_SETFL, 0)
        var on: Int32 = 1, patience = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))

        openClients += 1
        lastClient += 1
        let client = lastClient, answer = answer
        Thread.detachNewThread {
            Self.serve(fd) { request in Self.wait { await answer(request, client) } }
            close(fd)
            Task { @MainActor in
                self.openClients -= 1
                self.closed(client)
            }
        }
    }

    /// Until the client is gone.
    private nonisolated static func serve(_ fd: Int32, answer: (LinkRequest) -> LinkReply) {
        var lines = LinkLines()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            for line in lines.append(buffer[..<count]) {
                let reply = line.map { LinkRequest(line: $0).map(answer) ?? .error("bad request") } ?? .error("line too long")
                guard send(reply.line, to: fd) else { return }
            }
        }
    }

    private nonisolated static func send(_ data: Data, to fd: Int32) -> Bool {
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

    /// Runs `work` on the main actor while this (connection) thread waits.
    private nonisolated static func wait(for work: @escaping @MainActor () async -> LinkReply) -> LinkReply {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var reply = LinkReply.error("no answer")
        Task { @MainActor in
            reply = await work()
            done.signal()
        }
        done.wait()
        return reply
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
