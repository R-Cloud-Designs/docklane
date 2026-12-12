/// Windows that left full screen only so they could go to the Dock (macOS can't minimize a
/// full-screen window). When one is restored it goes back to full screen. Pure, unit tested.
public struct FullScreenMemory {
    private var windows: Set<WindowNumber> = []

    public init() {}

    public mutating func remember(_ window: WindowNumber) {
        windows.insert(window)
    }

    /// True once for a remembered window: it should return to full screen now.
    public mutating func takeRestore(_ window: WindowNumber) -> Bool {
        windows.remove(window) != nil
    }
}
