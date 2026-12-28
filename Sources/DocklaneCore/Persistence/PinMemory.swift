import Darwin
import Foundation

/// The pinned live previews, so they come back when Docklane starts again. Only for windows that are the same for
/// sure: number, app, process, the start of that process and the login all fit. Holds no titles.
public struct PinMemory: Codable, Equatable, Sendable {
    public struct Pin: Codable, Equatable, Sendable {
        let window: WindowNumber
        let bundleID: String
        let pid: Int32
        let start: Int64
        public let frame: CGRect

        /// Nil when the process of `window` is gone.
        public init?(_ window: DockWindow, frame: CGRect, start: Int64? = nil) {
            guard let start = start ?? PinMemory.start(of: window.pid) else { return nil }
            self.window = window.id
            bundleID = window.bundleID
            pid = window.pid
            self.start = start
            self.frame = frame
        }

        func isOf(_ other: DockWindow, start: (pid_t) -> Int64?) -> Bool {
            window == other.id && bundleID == other.bundleID && pid == other.pid && self.start == start(other.pid)
        }
    }

    let session: String
    let pins: [Pin]

    public init(_ pins: [Pin], session: String = LoginSession.current) {
        self.pins = pins
        self.session = session
    }

    /// The pins whose window is still there.
    public func found(among windows: [DockWindow], session: String = LoginSession.current,
                      start: (pid_t) -> Int64? = PinMemory.start) -> [(window: DockWindow, frame: CGRect)] {
        guard session == self.session else { return [] }
        return pins.compactMap { pin in windows.first { pin.isOf($0, start: start) }.map { ($0, pin.frame) } }
    }

    /// When the process began, in microseconds since 1970.
    public static func start(of pid: pid_t) -> Int64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
    }
}

/// Counts how often Docklane ended without saying goodbye: a crash, or it was killed.
public enum CrashCount {
    static let time: TimeInterval = 5 * 60

    /// Called once at each start. Returns how many bad ends there were in the last five minutes.
    /// The process is kept, not only that one runs: for a moment there can be two.
    public static func started(in defaults: UserDefaults, as pid: pid_t = getpid(), at now: Date = Date(),
                               isAlive: (pid_t) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> Int {
        var ends = (defaults.array(forKey: "badEnds") as? [Date] ?? []).filter { (0..<time).contains(now.timeIntervalSince($0)) }
        let last = pid_t(defaults.integer(forKey: "runningProcess"))
        if last > 0 && last != pid && !isAlive(last) { ends.append(now) }
        defaults.set(ends, forKey: "badEnds")
        defaults.set(Int(pid), forKey: "runningProcess")
        defaults.synchronize()
        return ends.count
    }

    public static func ended(in defaults: UserDefaults, as pid: pid_t = getpid()) {
        if defaults.integer(forKey: "runningProcess") == Int(pid) { defaults.set(0, forKey: "runningProcess") }
    }
}
