/// What the check a moment after a focus request does. Pure, unit tested.
///
/// Having the window focused is not enough: some apps (ChatGPT, measured) take a window-level
/// front request and become active without macOS switching to the window's full-screen
/// space, so the window is focused on a space nobody sees. Opening the app as the Dock does
/// switches there. Spotify (measured) goes further: active, yet it reports no focused window
/// while that window's desktop is not shown, so the app being in front is what counts.
public enum FocusFollowUp: Equatable, Sendable {
    /// The window is in front and in view.
    case done
    /// The window did not get focus: ask again.
    case refocus
    /// The app is in front but the window's space isn't shown: open the app, as the Dock does, to go there.
    case openApp

    /// - Parameters:
    ///   - appIsFront: the window's app is the frontmost app.
    ///   - hasFocus: the window itself is the focused window of the frontmost app.
    ///   - placement: where the window is now; nil when unknown.
    public static func decide(appIsFront: Bool, hasFocus: Bool, placement: SpacePlacement?) -> FocusFollowUp {
        if appIsFront || hasFocus, let placement, placement != .current { return .openApp }
        return hasFocus ? .done : .refocus
    }
}
