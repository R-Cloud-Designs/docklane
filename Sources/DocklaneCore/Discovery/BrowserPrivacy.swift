import Foundation

/// Whether a browser window is a private one. Its normal title is only the page's; the title it has for
/// VoiceOver says more ("… (Incognito)"). Pure, unit tested; Open Skydive has the same words.
public enum BrowserPrivacy {
    private static let browsers: Set<String> = [
        "browser", "safari", "chrome", "chromium", "brave", "firefox", "arc", "edge", "opera", "vivaldi", "orion", "comet", "dia",
        "zen", "duckduckgo", "floorp", "librewolf", "waterfox", "thorium", "sigmaos", "whale", "yandex",
    ]
    private static let marks = ["privat", "privé", "privad", "приват", "incognito", "inprivate"]

    public static func isBrowser(_ appName: String) -> Bool {
        appName.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { browsers.contains(String($0)) }
    }

    /// Nil when the title says nothing. A page about something private counts too: better once too often.
    public static func isPrivate(voiceOverTitle title: String?) -> Bool? {
        guard let title, !title.isEmpty else { return nil }
        let text = title.lowercased()
        return marks.contains { text.contains($0) }
    }
}
