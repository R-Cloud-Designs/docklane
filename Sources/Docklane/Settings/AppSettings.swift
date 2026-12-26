import AppKit
import DocklaneCore
import Observation

/// User preferences, persisted in UserDefaults. Observable so views and panels update live.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    /// The Dock's "Size": 0 = small, 1 = large.
    var size: Double { didSet { store(size, "size") } }
    /// Tiles without pictures: app icon, title and one line of information.
    var smallTiles: Bool { didSet { store(smallTiles, "smallTiles") } }
    var edge: PanelEdge { didSet { store(edge.rawValue, "edge") } }
    var autoHide: Bool { didSet { store(autoHide, "autoHide") } }
    /// No panel over a full-screen window; the keyboard shortcut still brings it.
    var hidesInFullScreen: Bool { didSet { store(hidesInFullScreen, "hidesInFullScreen") } }
    /// Seconds the panel stays after the pointer leaves it.
    var autoHideDelay: Double { didSet { store(autoHideDelay, "autoHideDelay") } }
    var showBackground: Bool { didSet { store(showBackground, "showBackground") } }
    /// The background spans the whole edge instead of ending at the tiles (only while auto-hide is off).
    var backgroundFillsEdge: Bool { didSet { store(backgroundFillsEdge, "backgroundFillsEdge") } }
    var alwaysShowTitles: Bool { didSet { store(alwaysShowTitles, "alwaysShowTitles") } }
    var labelOtherDesktops: Bool { didSet { store(labelOtherDesktops, "labelOtherDesktops") } }
    var minimizeOnFrontClick: Bool { didSet { store(minimizeOnFrontClick, "minimizeOnFrontClick") } }
    /// Move windows out of the panel's area (only while auto-hide is off).
    var keepWindowsClear: Bool { didSet { store(keepWindowsClear, "keepWindowsClear") } }
    var pinnedApps: [String] { didSet { store(pinnedApps, "pinnedApps") } }
    var pinnedOnAllDisplays: Bool { didSet { store(pinnedOnAllDisplays, "pinnedOnAllDisplays") } }
    var hotKey: HotKeyChoice { didSet { store(hotKey.rawValue, "hotKey") } }
    /// Shortcut for the window switcher (replaces the app switcher when it is ⌘Tab).
    var switcherShortcut: SwitcherShortcut { didSet { store(switcherShortcut.rawValue, "switcherShortcut") } }
    var desktopSwitcherEnabled: Bool { didSet { store(desktopSwitcherEnabled, "desktopSwitcherEnabled") } }
    var rememberDisplayLayouts: Bool { didSet { store(rememberDisplayLayouts, "rememberDisplayLayouts") } }
    var keyboardPlacement: Bool { didSet { store(keyboardPlacement, "keyboardPlacement") } }
    var windowRules: [WindowRule] {
        didSet { if let data = try? JSONEncoder().encode(windowRules) { store(data, "windowRules") } }
    }

    /// Apps whose previews are blurred everywhere (password managers, banking, chat…).
    var privateApps: [String] { didSet { store(privateApps, "privateApps") } }
    /// Large live preview next to the panel after hovering a tile.
    var peekEnabled: Bool { didSet { store(peekEnabled, "peekEnabled") } }
    var peekDelay: Double { didSet { store(peekDelay, "peekDelay") } }
    /// Hovering opens the window itself beside the panel instead of a picture of it.
    var hoverOpensWindow: Bool { didSet { store(hoverOpensWindow, "hoverOpensWindow") } }
    /// Previews follow their windows closely instead of every 30 seconds.
    var livePreviews: Bool { didSet { store(livePreviews, "livePreviews") } }
    /// The last windows show for a moment after a break (see `WorkTrail`).
    var showReturnCard: Bool { didSet { store(showReturnCard, "showReturnCard") } }
    /// Tiles with news stand out until the window is opened (see `Attention`).
    var callForAttention: Bool { didSet { store(callForAttention, "callForAttention") } }
    /// Apps whose tiles never stand out, unless the user follows a window.
    private(set) var silentApps: [String] { didSet { store(silentApps, "silentApps") } }
    /// Windows of one app share a tile in the panel.
    var groupWindows: Bool { didSet { store(groupWindows, "groupWindows") } }
    var showAudioIndicator: Bool { didSet { store(showAudioIndicator, "showAudioIndicator") } }
    var panelCurrentDesktopOnly: Bool { didSet { store(panelCurrentDesktopOnly, "panelCurrentDesktopOnly") } }
    var switcherCurrentDesktopOnly: Bool { didSet { store(switcherCurrentDesktopOnly, "switcherCurrentDesktopOnly") } }
    /// The window switcher also lists running apps that have no window, like the macOS one.
    var switcherShowsAppsWithoutWindows: Bool {
        didSet { store(switcherShowsAppsWithoutWindows, "switcherShowsAppsWithoutWindows") }
    }
    /// Shortcut that opens the panel for arrow-key navigation.
    var navigationHotKey: HotKeyChoice { didSet { store(navigationHotKey.rawValue, "navigationHotKey") } }

    var metrics: PanelMetrics { PanelMetrics(size: size, small: smallTiles) }

    func isPrivate(_ bundleID: String) -> Bool { privateApps.contains(bundleID) }

    func togglePrivate(_ bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if let index = privateApps.firstIndex(of: bundleID) {
            privateApps.remove(at: index)
        } else {
            privateApps.append(bundleID)
        }
    }

    func isSilent(_ bundleID: String) -> Bool { silentApps.contains(bundleID) }

    func toggleSilent(_ bundleID: String) {
        if isSilent(bundleID) { silentApps.removeAll { $0 == bundleID } } else { silentApps.append(bundleID) }
    }

    private let defaults = UserDefaults.standard

    /// A damaged rule is skipped, not the whole list; unreadable data is backed up first.
    private static func loadRules(from defaults: UserDefaults) -> [WindowRule] {
        guard let rules = StoredJSON.load([Lenient<WindowRule>].self, from: defaults, key: "windowRules").value else { return [] }
        let readable = rules.compactMap(\.value)
        if readable.count < rules.count, let data = defaults.data(forKey: "windowRules") {
            StoredJSON.keepBackup(of: data, in: defaults, key: "windowRules")
        }
        return readable
    }

    private init() {
        defaults.register(defaults: [
            "size": 0.25,
            "smallTiles": false,
            "hoverOpensWindow": true,
            "edge": PanelEdge.left.rawValue,
            "autoHide": false,
            "hidesInFullScreen": true,
            "autoHideDelay": 0.4,
            "showBackground": false,
            "backgroundFillsEdge": false,
            "alwaysShowTitles": false,
            "labelOtherDesktops": true,
            "minimizeOnFrontClick": false,
            "keepWindowsClear": true,
            "pinnedOnAllDisplays": false,
            "hotKey": HotKeyChoice.controlOptionD.rawValue,
            "switcherShortcut": SwitcherShortcut.commandTab.rawValue,
            "desktopSwitcherEnabled": true,
            "rememberDisplayLayouts": true,
            "keyboardPlacement": true,
            "peekEnabled": true,
            "peekDelay": 0.6,
            "livePreviews": true,
            "showReturnCard": true,
            "callForAttention": true,
            "groupWindows": true,
            "showAudioIndicator": true,
            "panelCurrentDesktopOnly": false,
            "switcherCurrentDesktopOnly": false,
            "switcherShowsAppsWithoutWindows": true,
            "navigationHotKey": HotKeyChoice.controlOptionK.rawValue,
        ])
        size = defaults.double(forKey: "size")
        smallTiles = defaults.bool(forKey: "smallTiles")
        hoverOpensWindow = defaults.bool(forKey: "hoverOpensWindow")
        edge = PanelEdge(rawValue: defaults.string(forKey: "edge") ?? "") ?? .left
        autoHide = defaults.bool(forKey: "autoHide")
        hidesInFullScreen = defaults.bool(forKey: "hidesInFullScreen")
        autoHideDelay = defaults.double(forKey: "autoHideDelay")
        showBackground = defaults.bool(forKey: "showBackground")
        backgroundFillsEdge = defaults.bool(forKey: "backgroundFillsEdge")
        alwaysShowTitles = defaults.bool(forKey: "alwaysShowTitles")
        labelOtherDesktops = defaults.bool(forKey: "labelOtherDesktops")
        minimizeOnFrontClick = defaults.bool(forKey: "minimizeOnFrontClick")
        keepWindowsClear = defaults.bool(forKey: "keepWindowsClear")
        pinnedApps = defaults.stringArray(forKey: "pinnedApps") ?? []
        pinnedOnAllDisplays = defaults.bool(forKey: "pinnedOnAllDisplays")
        hotKey = HotKeyChoice(rawValue: defaults.string(forKey: "hotKey") ?? "") ?? .controlOptionD
        switcherShortcut = SwitcherShortcut(rawValue: defaults.string(forKey: "switcherShortcut") ?? "") ?? .commandTab
        desktopSwitcherEnabled = defaults.bool(forKey: "desktopSwitcherEnabled")
        rememberDisplayLayouts = defaults.bool(forKey: "rememberDisplayLayouts")
        keyboardPlacement = defaults.bool(forKey: "keyboardPlacement")
        windowRules = Self.loadRules(from: defaults)
        privateApps = defaults.stringArray(forKey: "privateApps") ?? []
        peekEnabled = defaults.bool(forKey: "peekEnabled")
        peekDelay = defaults.double(forKey: "peekDelay")
        livePreviews = defaults.bool(forKey: "livePreviews")
        showReturnCard = defaults.bool(forKey: "showReturnCard")
        callForAttention = defaults.bool(forKey: "callForAttention")
        silentApps = defaults.stringArray(forKey: "silentApps") ?? []
        groupWindows = defaults.bool(forKey: "groupWindows")
        showAudioIndicator = defaults.bool(forKey: "showAudioIndicator")
        panelCurrentDesktopOnly = defaults.bool(forKey: "panelCurrentDesktopOnly")
        switcherCurrentDesktopOnly = defaults.bool(forKey: "switcherCurrentDesktopOnly")
        switcherShowsAppsWithoutWindows = defaults.bool(forKey: "switcherShowsAppsWithoutWindows")
        navigationHotKey = HotKeyChoice(rawValue: defaults.string(forKey: "navigationHotKey") ?? "") ?? .controlOptionK
    }

    private func store(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    func isPinned(_ bundleID: String) -> Bool { pinnedApps.contains(bundleID) }

    func togglePinned(_ bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if let index = pinnedApps.firstIndex(of: bundleID) {
            pinnedApps.remove(at: index)
        } else {
            pinnedApps.append(bundleID)
        }
    }

    /// The macOS Dock's edge, to warn when both would pop up together.
    var dockSharesEdge: Bool {
        (UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "bottom") == edge.rawValue
    }
}

/// Global shortcut presets (show / hide panel, keyboard navigation).
enum HotKeyChoice: String, CaseIterable, Identifiable {
    case none
    case controlOptionD
    case controlOptionK
    case controlOptionSpace
    case optionCommandP

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return String(localized: "None")
        case .controlOptionD: return "⌃⌥D"
        case .controlOptionK: return "⌃⌥K"
        case .controlOptionSpace: return "⌃⌥Space"
        case .optionCommandP: return "⌥⌘P"
        }
    }
}

/// Which modifier + Tab opens the window switcher.
enum SwitcherShortcut: String, CaseIterable, Identifiable {
    case commandTab, optionTab, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .commandTab: return "⌘Tab"
        case .optionTab: return "⌥Tab"
        case .off: return String(localized: "Off")
        }
    }

    /// Modifier held with Tab.
    var trigger: CGEventFlags? {
        switch self {
        case .commandTab: .maskCommand
        case .optionTab: .maskAlternate
        case .off: nil
        }
    }

    /// The desktop switcher's modifier: ⌥, or ⌃⌥ when the window switcher already uses ⌥Tab.
    var desktopTrigger: CGEventFlags {
        self == .optionTab ? [.maskControl, .maskAlternate] : .maskAlternate
    }

    var desktopTitle: String { self == .optionTab ? "⌃⌥Tab" : "⌥Tab" }
}

/// Per-app interface language, stored as this app's AppleLanguages and applied on relaunch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en", turkish = "tr", chinese = "zh-Hans", hindi = "hi", spanish = "es"
    case arabic = "ar", french = "fr", bengali = "bn", portuguese = "pt", russian = "ru"
    case indonesian = "id"
    var id: String { rawValue }

    /// Each language in its own name, so people can find theirs whatever the current language.
    var title: String {
        switch self {
        case .system: return String(localized: "System")
        case .english: return "English"
        case .turkish: return "Türkçe"
        case .chinese: return "简体中文"
        case .hindi: return "हिन्दी"
        case .spanish: return "Español"
        case .arabic: return "العربية"
        case .french: return "Français"
        case .bengali: return "বাংলা"
        case .portuguese: return "Português"
        case .russian: return "Русский"
        case .indonesian: return "Bahasa Indonesia"
        }
    }

    static var current: AppLanguage {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let languages = UserDefaults.standard.persistentDomain(forName: bundleID)?["AppleLanguages"] as? [String],
              let first = languages.first
        else { return .system }
        return matching(first) ?? .system
    }

    /// The language for a preferred-language code such as "pt-BR" or "zh-Hans-CN".
    static func matching(_ code: String) -> AppLanguage? {
        let languages = allCases.filter { $0 != .system }
        return LanguageCode.match(code, in: languages.map(\.rawValue)).flatMap(AppLanguage.init(rawValue:))
    }

    func apply() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([rawValue], forKey: "AppleLanguages")
        }
    }
}

/// Quits and reopens the app (after granting Screen Recording or changing the language).
/// Opens the new instance first: a helper process started by the app would be killed together
/// with it, so it could not reopen anything.
@MainActor
enum Relauncher {
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}
