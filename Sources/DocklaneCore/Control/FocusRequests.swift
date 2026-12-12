/// Only the latest focus request may retry: an older one, checking a moment later, would see
/// the newer window in front and pull its own window back over it. Pure, unit tested.
public struct FocusRequests {
    private var latest = 0

    public init() {}

    /// Starts a request; every earlier one stops being current.
    public mutating func begin() -> Int {
        latest += 1
        return latest
    }

    public func isCurrent(_ request: Int) -> Bool { request == latest }
}
