import AppKit

/// The running app with a process id.
///
/// `NSRunningApplication(processIdentifier:)` alone is not enough: inside Docklane it returned
/// nil for apps that were running (measured during desktop switches: about one call in seven,
/// while `NSWorkspace.runningApplications` still listed the app and the process was alive).
/// Taken as "the app quit", that dropped switches to the chosen window.
public enum RunningApps {
    public static func app(for pid: pid_t) -> NSRunningApplication? {
        resolve(pid,
                direct: { NSRunningApplication(processIdentifier: $0) },
                listed: { NSWorkspace.shared.runningApplications },
                pidOf: \.processIdentifier)
    }

    /// The direct lookup, else the workspace's list of running apps.
    static func resolve<App>(_ pid: pid_t, direct: (pid_t) -> App?, listed: () -> [App],
                             pidOf: (App) -> pid_t) -> App? {
        direct(pid) ?? listed().first { pidOf($0) == pid }
    }
}
