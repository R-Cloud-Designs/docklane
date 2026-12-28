import AppKit

/// Whether a browser window is a private one. Its normal title is only the page's; the title it has for
/// VoiceOver says more ("… (Incognito)"). Unit tested.
public enum BrowserPrivacy {
    private static let browsers: Set<String> = [
        "browser", "safari", "chrome", "chromium", "brave", "firefox", "arc", "edge", "opera", "vivaldi", "orion", "comet", "dia",
        "zen", "duckduckgo", "floorp", "librewolf", "waterfox", "thorium", "sigmaos", "whale", "yandex",
    ]
    private static let marks = ["privat", "privé", "privad", "приват", "incognito", "inprivate"]

    public static func isBrowser(_ appName: String) -> Bool {
        appName.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { browsers.contains(String($0)) }
    }

    /// Bundle ids of the apps that open web pages, whatever their name.
    public static var webApps: Set<String> {
        guard let page = URL(string: "https://example.com") else { return [] }
        return Set(NSWorkspace.shared.urlsForApplications(toOpen: page).compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    /// Nil when nobody can be sure. A page about something private counts as private: better once too often.
    /// False only for Chrome, when the title is exactly the page and Chrome's name: a private or a guest window has a
    /// word more, and so has one with a profile. Other browsers do not say it for sure.
    public static func isPrivate(_ window: DockWindow, voiceOverTitle text: String?) -> Bool? {
        guard let text else { return nil }
        if marks.contains(where: text.lowercased().contains) { return true }
        guard !window.title.isEmpty, ["com.google.chrome", "org.chromium."].contains(where: window.bundleID.lowercased().hasPrefix) else { return nil }
        return text == window.title + " - " + window.appName ? false : nil
    }
}
