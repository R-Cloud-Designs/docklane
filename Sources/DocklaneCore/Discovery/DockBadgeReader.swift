import AppKit
import ApplicationServices

/// Reads the red notification badges ("3", "•") from the macOS Dock's accessibility tree,
/// keyed by bundle identifier. Works while the Dock is auto-hidden.
@MainActor
public enum DockBadgeReader {
    public static func badges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return [:]
        }
        var badges: [String: String] = [:]
        let root = AccessibilityInspector.application(dock.processIdentifier)
        for list in AccessibilityInspector.children(root) {
            for item in AccessibilityInspector.children(list) {
                guard AccessibilityInspector.string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
                      let badge = AccessibilityInspector.string(item, "AXStatusLabel"),
                      !badge.isEmpty,
                      // Not the title: names can differ (WhatsApp's starts with an invisible mark).
                      let url = AccessibilityInspector.copyValue(item, kAXURLAttribute) as? URL,
                      let bundleID = Bundle(url: url)?.bundleIdentifier
                else { continue }
                badges[bundleID] = badge
            }
        }
        return badges
    }
}
