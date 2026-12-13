/// What the check a moment after a focus request does. Pure, unit tested.
///
/// Having the window focused is not enough: some apps (ChatGPT, measured) take a window-level
/// front request and become active without macOS switching to the window's full-screen
/// space, so the window is focused on a space nobody sees. Opening the app as the Dock does
/// switches there.
public enum FocusFollowUp: Equatable, Sendable {
    /// The window is in front and in view.
    case done
    /// The window did not get focus: ask again.
    case refocus
    /// The window has focus but its space isn't shown: open the app, as the Dock does, to go there.
    case openApp

    /// - Parameter placement: where the window is now; nil when unknown.
    public static func decide(hasFocus: Bool, placement: SpacePlacement?) -> FocusFollowUp {
        guard hasFocus else { return .refocus }
        if let placement, placement != .current { return .openApp }
        return .done
    }
}
