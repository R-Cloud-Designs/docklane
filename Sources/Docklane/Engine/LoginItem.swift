import AppKit
import DocklaneCore
import ServiceManagement

/// "Open at login". macOS itself starts Docklane then, and again after a crash (a launch agent inside the app). It
/// only watches the copy that it started, so one opened by hand lets it start another and quits.
/// When the agent does not work, the plain login item does what it always did.
@MainActor
enum LoginItem {
    nonisolated static let label = "io.github.mertdurukan.docklane.agent"
    /// As many bad ends in five minutes, and Docklane stays closed.
    nonisolated static let maximumBadEnds = 3

    private static let agent = SMAppService.agent(plistName: label + ".plist")
    private static let key = "opensAtLogin", buildKey = "agentBuild"
    private static var service: String { "gui/\(getuid())/\(label)" }

    /// macOS started this copy and watches it.
    nonisolated static var isWatched: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? (SMAppService.mainApp.status == .enabled)
    }

    static var status: SMAppService.Status {
        let plain = SMAppService.mainApp.status
        return plain == .enabled || agent.status == .notFound ? plain : agent.status
    }

    /// At the start of a copy that was opened by hand. True when macOS runs another one now: this one must quit.
    static func handsOver() async -> Bool {
        guard !isWatched else { return false }
        guard isOn else {
            if agent.status == .enabled { try? await agent.unregister() }
            return false
        }
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else { return false }
        UserDefaults.standard.set(true, forKey: key)
        await register()
        guard agent.status == .enabled else {
            linkLog.notice("macOS does not watch Docklane, status \(agent.status.rawValue, privacy: .public)")
            // Switched off in System Settings: that is an answer.
            if agent.status != .requiresApproval { try? SMAppService.mainApp.register() }
            return false
        }
        // Not waited for: the looks below are the time limit.
        Task { _ = await launchctl("kickstart", service) }
        // The same process, alive for a second: one that macOS refuses, or that ends at once, takes nothing over.
        var last: Int32?, seen = 0
        for _ in 0..<40 where seen < 5 {
            let pid = watchedCopy(in: await launchctl("print", service))
            seen = pid == nil ? 0 : pid == last ? seen + 1 : 1
            last = pid
            if seen < 5 { try? await Task.sleep(for: .milliseconds(250)) }
        }
        guard isOn else { // switched off meanwhile
            try? await agent.unregister()
            return false
        }
        guard seen == 5 else {
            linkLog.error("macOS did not start Docklane, so this copy goes on")
            // Or it could still come, and there would be two.
            try? await agent.unregister()
            try? SMAppService.mainApp.register()
            return false
        }
        try? await SMAppService.mainApp.unregister()
        return true
    }

    /// The watched copy stays alone, also when macOS started it late (allowed in System Settings while another one
    /// ran). After a moment, so the other one is there as long as this one could still fail.
    static func endOthers() {
        Task {
            try? await Task.sleep(for: .seconds(5))
            let mine = NSRunningApplication.current
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            where other != mine && other.bundleURL?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL {
                linkLog.notice("another copy still ran and was ended")
                other.terminate()
            }
        }
    }

    /// macOS may refuse to start a new build that it knows only by the old one.
    private static func register() async {
        let file = Bundle.main.executableURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]) }
        let build = file?.contentModificationDate?.timeIntervalSince1970 ?? 0
        if agent.status == .enabled, UserDefaults.standard.double(forKey: buildKey) != build { try? await agent.unregister() }
        // Right after it was taken away macOS can say no for a moment.
        for _ in 0..<6 where agent.status != .enabled && agent.status != .requiresApproval {
            do { try agent.register() } catch { try? await Task.sleep(for: .milliseconds(500)) }
        }
        if agent.status == .enabled { UserDefaults.standard.set(build, forKey: buildKey) }
    }

    static func set(_ isOn: Bool) async {
        UserDefaults.standard.set(isOn, forKey: key)
        if isOn {
            if await handsOver() { return NSApp.terminate(nil) }
            if !isWatched && self.isOn && agent.status != .enabled && agent.status != .requiresApproval { try? SMAppService.mainApp.register() }
            return
        }
        try? await SMAppService.mainApp.unregister()
        // Without its agent macOS ends this copy. The other one takes the agent away, then it goes on.
        if isWatched { openAnother {} } else if agent.status == .enabled { try? await agent.unregister() }
    }

    /// Quits and opens Docklane again.
    static func restart() {
        guard isWatched else { return openAnother { NSApp.terminate(nil) } }
        // In case macOS ends this copy without a word.
        WindowLoan.shared.endNow()
        CrashCount.ended(in: .standard)
        Task { _ = await launchctl("kickstart", "-k", service) }
    }

    /// Opens the new instance first: a helper process started by the app would be killed together
    /// with it, so it could not reopen anything.
    private static func openAnother(then: @escaping @MainActor () -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in then() }
        }
    }

    /// The process in what `launchctl print` says of the agent; nil when it does not run.
    nonisolated static func watchedCopy(in text: String) -> Int32? {
        text.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("pid = ") }.flatMap { Int32($0.dropFirst(6)) }
    }

    private nonisolated static func launchctl(_ arguments: String...) async -> String {
        await Task.detached {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: "/bin/launchctl")
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return "" }
            let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }.value
    }
}
