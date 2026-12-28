import AppKit
import DocklaneCore
import SwiftUI

/// In the last five minutes, see `CrashCount`.
nonisolated(unsafe) private var badEnds = 0

@main
private enum Main {
    static func main() {
        // Before the first line that anything prints.
        if (0...2).contains(where: LinkPeer.isNamedConnection) { exit(1) }
        if LoginItem.isWatched {
            // Counted before anything can crash. Again and again: macOS would start it for ever.
            badEnds = CrashCount.started(in: .standard)
            guard badEnds < LoginItem.maximumBadEnds else {
                linkLog.error("too many bad ends, Docklane stays closed")
                CrashCount.ended(in: .standard)
                exit(0)
            }
        }
        DocklaneApp.main()
    }
}

struct DocklaneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            QuickControls()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) { SettingsMenuItem() }
        }
    }
}

/// The app menu's Settings… item (⌘,), routed through `SettingsWindow` like the popover's button.
private struct SettingsMenuItem: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") {
            openSettings()
            SettingsWindow.bringToFront()
        }
        .keyboardShortcut(",")
    }
}

/// The menu bar icon; it carries a dot while a permission Docklane needs is off.
private struct MenuBarLabel: View {
    var body: some View {
        if PermissionMonitor.shared.state.allGranted {
            Image(nsImage: MenuBarIcon.image)
                .accessibilityLabel(Text(verbatim: "Docklane"))
        } else {
            Image(nsImage: MenuBarIcon.attentionImage)
                .accessibilityLabel(Text("Docklane – a permission is off"))
        }
    }
}

/// The menu bar popover: the controls people reach for every day, one click away.
private struct QuickControls: View {
    @Bindable private var settings = AppSettings.shared
    private var panels: PanelController { .shared }
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 28, height: 28)
                Text(verbatim: "Docklane").font(.headline)
                Spacer()
                Button {
                    panels.toggle()
                } label: {
                    Label(settings.autoHide ? "Show Panel" : "Hide Panel",
                          systemImage: settings.autoHide ? "eye" : "eye.slash")
                }
                .help(settings.autoHide ? "Keep the panel always visible" : "Hide the panel until the pointer reaches the screen edge")
                .controlSize(.regular)
            }

            PermissionWarning()

            VStack(alignment: .leading, spacing: 6) {
                Text("Panel size").font(.subheadline.weight(.medium))
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.grid.1x2").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $settings.size, in: 0...1)
                    Image(systemName: "rectangle.grid.1x2.fill").foregroundStyle(.secondary)
                }
            }

            // Label above the control, like Panel size: beside it, longer translations wrap.
            VStack(alignment: .leading, spacing: 6) {
                Text("Panel position").font(.subheadline.weight(.medium))
                Picker("Panel position", selection: $settings.edge) {
                    Text("Left").tag(PanelEdge.left)
                    Text("Top").tag(PanelEdge.top)
                    Text("Bottom").tag(PanelEdge.bottom)
                    Text("Right").tag(PanelEdge.right)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Small tiles", isOn: $settings.smallTiles)
                Toggle("Show panel background", isOn: $settings.showBackground)
                Toggle("Always show window titles", isOn: $settings.alwaysShowTitles)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Picker("Window switcher shortcut", selection: $settings.switcherShortcut) {
                ForEach(SwitcherShortcut.allCases) { Text($0.title).tag($0) }
            }

            Menu {
                ForEach(WorkspaceManager.shared.profiles) { profile in
                    if let number = profile.hotKey {
                        Button(profile.name) { WorkspaceManager.shared.restore(profile) }
                            .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [.control, .option, .command])
                    } else {
                        Button(profile.name) { WorkspaceManager.shared.restore(profile) }
                    }
                }
                if !WorkspaceManager.shared.profiles.isEmpty { Divider() }
                Button("Save Layout…") { SaveWorkspaceDialog.run() }
                Button("Undo Last Arrangement") { WorkspaceManager.shared.undo() }
                    .keyboardShortcut("z", modifiers: [.control, .option])
                    .disabled(!WorkspaceManager.shared.canUndo)
            } label: {
                Label("Window Layouts", systemImage: "rectangle.3.group")
            }

            Divider()

            HStack {
                Button("Settings…") {
                    openSettings()
                    SettingsWindow.bringToFront()
                }
                .keyboardShortcut(",")
                Spacer()
                Button("Quit Docklane") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

/// The Settings window of an accessory app opens behind other apps and is not raised when it
/// is already open; activate Docklane and bring it to the front every time.
/// It also stays on the desktop it was first opened on, so from a full-screen app it opened
/// out of sight; it now moves to the space in view, a full-screen app's space included.
@MainActor
enum SettingsWindow {
    static func bringToFront() {
        NSApp.activate()
        Task { @MainActor in
            // The window is created asynchronously on first open.
            for _ in 0..<10 {
                if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("Settings") == true && $0.isVisible }) {
                    configure(window)
                    // SwiftUI resets the behaviour when it reopens the window and puts it back on
                    // the desktop it was on; joining every space for a moment brings it into view.
                    if !window.isOnActiveSpace {
                        window.collectionBehavior.remove(.moveToActiveSpace)
                        window.collectionBehavior.insert(.canJoinAllSpaces)
                        window.orderFront(nil)
                        window.collectionBehavior.remove(.canJoinAllSpaces)
                        window.collectionBehavior.insert(.moveToActiveSpace)
                    }
                    window.makeKeyAndOrderFront(nil)
                    window.orderFrontRegardless()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Lets the window open in the space in view, a full-screen app's space included.
    static func configure(_ window: NSWindow) {
        // SwiftUI marks it fullScreenNone, which AppKit lets win over fullScreenAuxiliary.
        window.collectionBehavior.remove(.fullScreenNone)
        window.collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissionsWindow = PermissionsWindow()
    private let clearance = WindowClearance()
    private var permissionTimer: Timer?
    private var termination: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // macOS says so when the agent goes, and the installer: borrowed windows go back first.
        signal(SIGTERM, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termination.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        termination.resume()
        self.termination = termination
        if LoginItem.isWatched {
            LoginItem.endOthers()
            return begin()
        }
        Task { if await LoginItem.handsOver() { NSApp.terminate(nil) } else { begin() } }
    }

    private func begin() {
        if !LoginItem.isWatched { badEnds = CrashCount.started(in: .standard) }
        linkLog.notice("start, watched by macOS: \(LoginItem.isWatched, privacy: .public), bad ends in five minutes: \(badEnds, privacy: .public)")
        if Permissions.allGranted {
            start()
        } else {
            permissionsWindow.show()
            Permissions.promptForMissing()
            waitForPermissions()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        WindowLoan.shared.endNow()
        CrashCount.ended(in: .standard)
    }

    private func waitForPermissions() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Permissions.allGranted else { return }
                self.permissionTimer?.invalidate()
                self.permissionsWindow.close()
                self.start()
            }
        }
    }

    private func start() {
        let engine = WindowEngine.shared
        let panels = PanelController.shared
        let monitor = PermissionMonitor.shared
        monitor.onChange = { reaction in
            if reaction.stopKeyTaps {
                WindowSwitcher.shared.stopKeyTap()
                DesktopSwitcher.shared.stopKeyTap()
            }
            if reaction.restartAccessibilityWork {
                WindowSwitcher.shared.startKeyTap()
                DesktopSwitcher.shared.startKeyTap()
                engine.accessibilityRestored()
            }
            if reaction.resumeCaptures { engine.viewerAppeared() }
        }
        monitor.start()
        engine.onWindowsChanged = { [weak self] in
            self?.clearance.enforceSoon()
            WorkspaceManager.shared.windowsChanged()
            LivePins.shared.windowsChanged(engine.windows)
        }
        engine.onGeometryChanged = { [weak self] _ in self?.clearance.enforceSoon() }
        engine.isAnyoneLooking = { panels.isAnyPanelVisible || WindowSwitcher.shared.isOpen || DesktopSwitcher.shared.isOpen }
        panels.onLayoutChanged = { [weak self] in self?.clearance.enforceSoon() }
        engine.start()
        // Not after two crashes in a short time: a pin could be the reason.
        if badEnds < 2 { LivePins.shared.restore(among: engine.windows) }
        panels.start()
        WindowSwitcher.shared.start()
        DesktopSwitcher.shared.start()
        WorkspaceManager.shared.start()
        KeyboardPlacer.start()
        WindowRules.start()
        GnomonLink.shared.start()
    }
}
