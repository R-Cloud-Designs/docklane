import AppKit
import DocklaneCore
import os

private let scrollLog = Logger(subsystem: "io.github.mertdurukan.docklane", category: "pinscroll")

/// A vertical scroll bar of another app.
struct ScrollBar {
    /// Heights in points.
    let visible: CGFloat
    let content: CGFloat
    /// 0 at the top, 1 at the end.
    let read: () -> Double?
    let write: (Double) -> Bool
}

/// Scrolls a window from its pinned copy by moving its scroll bar through Accessibility. No event is
/// sent, so the pointer, the keyboard and the window in front stay as they are.
@MainActor
final class PinScroller {
    private let find: (CGPoint) -> ScrollBar?
    private let refuse: () -> Void
    private var bar: ScrollBar?
    private var lastEvent: TimeInterval = -.infinity
    private var distance: CGFloat = 0
    private var before: Double?
    private var ignored = 0

    /// A pause this long ends a scroll; the next one looks again what is under the pointer.
    private static let pause: TimeInterval = 0.3
    /// Some apps say yes and do nothing.
    private static let patience = 5

    /// `find`: the scroll bar for a point of the window. `refuse`: there is none that moves; called once
    /// per scroll.
    init(find: @escaping (CGPoint) -> ScrollBar?, refuse: @escaping () -> Void) {
        self.find = find
        self.refuse = refuse
    }

    /// `point` in the window, nil beside it. True when `flush` has something to do.
    func scroll(_ distance: CGFloat, at point: CGPoint?, time: TimeInterval) -> Bool {
        if time - lastEvent > Self.pause {
            (self.distance, before, ignored) = (0, nil, 0)
            bar = point.flatMap(find)
            if bar == nil { refuse() }
        }
        lastEvent = time
        guard bar != nil, distance != 0 else { return false }
        self.distance += distance
        return true
    }

    /// Moves the bar by all that came in since the last time.
    func flush() {
        guard let bar, distance != 0 else { return }
        guard let now = bar.read(), let next = PinScroll.place(now, after: distance, visible: bar.visible, content: bar.content) else { return stop() }
        distance = 0
        // At its end already.
        guard next != now else { return before = nil }
        ignored = before == now ? ignored + 1 : 0
        before = now
        if ignored >= Self.patience || !bar.write(next) { stop() }
    }

    private func stop() {
        bar = nil
        distance = 0
        refuse()
    }
}

extension PinScroller {
    /// For tests: with the user default `scrollReport` set, writes to the log which open apps have a scroll
    /// bar in the middle of a window that a pin could move. Moves nothing, and leaves out blurred apps and
    /// those in the default's list.
    static func report() {
        guard let skipped = UserDefaults.standard.stringArray(forKey: "scrollReport") else { return }
        UserDefaults.standard.removeObject(forKey: "scrollReport")
        Task {
            try? await Task.sleep(for: .seconds(5))
            let windows = WindowEngine.shared.windows.filter { !$0.isMinimized && !skipped.contains($0.bundleID) && !AppSettings.shared.isPrivate($0.bundleID) }
            for (app, windows) in Dictionary(grouping: windows, by: \.bundleID).sorted(by: { $0.key < $1.key }) {
                let window = windows[0], bar = ScrollBar.of(window, at: CGPoint(x: window.bounds.width / 2, y: window.bounds.height / 2))
                scrollLog.notice("scroll report: \(app, privacy: .public) \(bar?.read() == nil ? "no" : "yes", privacy: .public)")
                await Task.yield()
            }
            scrollLog.notice("scroll report: end")
        }
    }
}

extension ScrollBar {
    /// The search waits this long for an app, on the main thread.
    private static let budget: TimeInterval = 0.2
    private static let timeout: Float = 0.1

    /// The innermost scroll bar around `point` (from the top left of `window`) that can be moved.
    @MainActor
    static func of(_ window: DockWindow, at point: CGPoint) -> ScrollBar? {
        guard let root = AccessibilityInspector.element(for: window.id, pid: window.pid), let area = frame(of: root) else { return nil }
        let end = Date(timeIntervalSinceNow: budget)
        return PinScroll.innermost(at: CGPoint(x: area.minX + point.x, y: area.minY + point.y), in: root, frame: frame(of:),
                                   children: AccessibilityInspector.children, isOver: { Date() > end }, pick: bar(of:))
    }

    @MainActor
    private static func bar(of area: AXUIElement) -> ScrollBar? {
        guard AccessibilityInspector.string(area, kAXRoleAttribute) == kAXScrollAreaRole, let visible = frame(of: area)?.height,
              let value = AccessibilityInspector.copyValue(area, kAXVerticalScrollBarAttribute), CFGetTypeID(value) == AXUIElementGetTypeID(),
              let content = (AccessibilityInspector.copyValue(area, kAXContentsAttribute) as? [AXUIElement])?.compactMap({ frame(of: $0)?.height }).max(),
              content - visible >= 1 else { return nil }
        let bar = value as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, timeout)
        var isSettable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &isSettable) == .success, isSettable.boolValue else { return nil }
        return ScrollBar(visible: visible, content: content) {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(bar, kAXValueAttribute as CFString, &value) == .success else { return nil }
            return (value as? NSNumber)?.doubleValue
        } write: {
            AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, $0 as CFNumber) == .success
        }
    }

    /// On screen, from the top left. The first question to an element, so it sets how long it may take.
    @MainActor
    private static func frame(of element: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(element, timeout)
        var frame = CGRect.zero
        guard let origin = AccessibilityInspector.copyValue(element, kAXPositionAttribute), CFGetTypeID(origin) == AXValueGetTypeID(),
              let size = AccessibilityInspector.copyValue(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(origin as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
}
