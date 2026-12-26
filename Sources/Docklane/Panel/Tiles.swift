import AppKit
import DocklaneCore
import SwiftUI

// MARK: - Window tile

/// The tile of several windows of one app shows the one used last, and their number. Open, it is
/// the title above their own tiles.
struct TileGroup {
    let count: Int
    let isOpen: Bool
    let open: () -> Void
}

/// One window: its live picture with a caption under it (icon, title, state), on a plate whose
/// colour tells the state. Small tiles are the caption alone, with a line of information.
struct WindowTile: View {
    let window: DockWindow
    let image: NSImage?
    let customLabel: String?
    let isFocused: Bool
    var isKeyboardSelected = false
    /// Has news: a light runs around it, then an orange line stays, until the window is opened.
    var call: CallReason?
    let badge: String?
    var isPlayingAudio = false
    /// Its picture keeps changing (a build, an assistant at work).
    var isBusy = false
    /// The user keeps an eye on it.
    var follow: Follow?
    /// What a linked app (Gnomon) knows about it.
    var mark: LinkMark?
    let metrics: PanelMetrics
    let edge: PanelEdge
    /// Screen area outside the panel, for "Fill Screen".
    let usableFrame: CGRect
    var group: TileGroup?

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var settings: AppSettings { .shared }

    private var appIcon: NSImage? { AppIcons.icon(for: window.pid) }
    private var windowTitle: String { customLabel ?? window.displayTitle }
    private var title: String { group == nil ? windowTitle : window.appName }
    private var isCalling: Bool { call != nil }
    private var isFolded: Bool { window.isMinimized || window.isAppWithoutWindows || group?.isOpen == true }
    private var isPrivate: Bool { settings.isPrivate(window.bundleID) }
    /// The words of a mark are hidden like the picture. Without them nobody can answer a question; a Stop
    /// needs none.
    private var line: String? { isPrivate || isQuiet ? nil : mark?.line }
    private var question: LinkMark.Question? { isQuiet || isPrivate && mark?.state != .working ? nil : mark?.question }
    /// Asked in one place, the other app's own: here only a small bell.
    private var isQuiet: Bool { mark?.isQuiet == true }

    var body: some View {
        let size = metrics.plateSize(imageSize: image?.size, edge: edge, isMinimized: isFolded)
        let shape = RoundedRectangle(cornerRadius: Plate.corner, style: .continuous)
        let picture = CGSize(width: size.width - 2 * PanelMetrics.pictureInset,
                             height: size.height - PanelMetrics.pictureInset - metrics.captionHeight)
        let showsPicture = !metrics.isSmall && picture.height > 0

        let asks = question != nil, isWide = asks && !edge.isVertical
        // Small tiles have the question beside or under the caption, the others on the picture.
        let layout = isWide && !showsPicture ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))

        layout {
            if showsPicture {
                pictureView(picture)
                    .padding([.top, .horizontal], PanelMetrics.pictureInset)
                    .transition(.opacity)
            }
            caption
                .frame(idealWidth: size.width, maxWidth: isWide && !showsPicture ? size.width : .infinity)
                .frame(height: showsPicture ? metrics.captionHeight : size.height)
            if asks && !showsPicture {
                answerCard
                    .clipShape(RoundedRectangle(cornerRadius: Plate.corner - PanelMetrics.pictureInset, style: .continuous))
                    .padding(isWide ? [.trailing] : [.horizontal, .bottom], PanelMetrics.pictureInset)
                    .transition(.opacity)
            }
        }
            // A question makes its tile longer along the edge, never deeper.
            .fixedSize(horizontal: isWide, vertical: asks && !isWide)
            .frame(width: isWide ? nil : size.width, height: asks && !isWide ? nil : size.height)
            .background(shape.fill(plateFill))
            .background { if group?.isOpen == false { NextInStack() } }
            .overlay {
                if isCalling && !isFocused {
                    RunningLight()
                } else if follow != nil || isAtWork {
                    FollowLight(color: isFocused ? .white : .controlAccentColor, isMoving: mark?.isPaused != true && (isBusy || isAtWork),
                                progress: isAtWork ? mark?.progress : nil)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay { if isKeyboardSelected { shape.strokeBorder(.primary, lineWidth: 3) } }
            .anchorPreference(key: FocusedTile.self, value: .bounds) { isFocused ? $0 : nil }
            .animation(Motion.settle(reduceMotion), value: isCalling)
            .animation(Motion.settle(reduceMotion), value: follow != nil || isAtWork)
            .animation(Motion.settle(reduceMotion), value: window.isMinimized)
            .animation(Motion.settle(reduceMotion), value: asks)
            .animation(Motion.quick(reduceMotion), value: isHovered)
            .animation(Motion.quick(reduceMotion), value: isFocused)
            .contentShape(Rectangle())
            .onHover { isInside in
                isHovered = isInside
                guard group == nil, !window.isAppWithoutWindows else { return }
                if isInside { PeekController.shared.hoverBegan(window) } else { PeekController.shared.hoverEnded(window) }
            }
            // Passing over a group does not open it.
            .task(id: isHovered) {
                guard isHovered, let group, !group.isOpen else { return }
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { group.open() }
            }
            .onTapGesture(perform: activate)
            .contextMenu { menu }
            .help(status(.wide).map { "\(title)\n\($0)" } ?? title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(group.map { Text(verbatim: "\(window.appName), \(String(localized: "\($0.count) windows"))") }
                ?? Text(verbatim: window.title.isEmpty ? window.appName : "\(window.appName), \(title)"))
            .accessibilityValue(status(.wide).map { Text(verbatim: $0) } ?? (window.isMinimized ? Text("Minimized") : (isFocused ? Text("Active") : Text(verbatim: ""))))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { if let group, !group.isOpen { group.open() } else { activate() } }
            .accessibilityActions {
                // Any program can press these, Gnomon too, so they are there only for VoiceOver.
                if NSWorkspace.shared.isVoiceOverEnabled, let mark, let question, GnomonLink.shared.answered(mark) == nil {
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { index, text in
                        Button { GnomonLink.shared.choose(index, of: mark) } label: { Text(verbatim: text) }
                    }
                }
            }
    }

    // MARK: Look

    private var isDimmed: Bool { window.isMinimized && !isCalling && !isHovered }
    /// Text and symbols: the active tile's plate is drawn behind the tiles, see `Plate`.
    private var ink: Color { isFocused ? .white : .primary }

    private var plateFill: Color {
        if isFocused { return .clear }
        if isHovered { return Plate.hovered(onBackground: settings.showBackground) }
        guard settings.showBackground else { return Plate.veil }
        return group?.isOpen == false ? .primary.opacity(0.07) : .clear
    }

    private func pictureView(_ size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: Plate.corner - PanelMetrics.pictureInset, style: .continuous)
        return picture(size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
            .overlay(alignment: .topLeading) {
                if settings.labelOtherDesktops, let label = SpaceChip.label(for: window.space) {
                    SpaceChip(text: label.text, systemImage: label.symbol).padding(6)
                }
            }
            .shadow(color: .black.opacity(isHovered ? 0.4 : 0.18), radius: isHovered ? 8 : 2.5, y: isHovered ? 5 : 1.5)
            .scaleEffect(isHovered && !reduceMotion ? 1.02 : 1, anchor: .bottom)
    }

    @ViewBuilder
    private func picture(_ size: CGSize) -> some View {
        if question != nil {
            answerCard
                .frame(minWidth: size.width, minHeight: size.height, maxHeight: edge.isVertical ? nil : size.height, alignment: .bottom)
                .background { GeometryReader { content($0.size) } }
        } else {
            content(size).frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private var answerCard: some View {
        if let mark, let question {
            AnswerCard(question: question, line: mark.isPaused ? String(localized: "Paused") : line, isStep: mark.state == .working, answered: GnomonLink.shared.answered(mark), fontSize: metrics.fontSize,
                       isWide: !edge.isVertical, isOneRow: metrics.isSmall && !edge.isVertical,
                       choose: { GnomonLink.shared.choose($0, of: mark) }, open: activate)
        }
    }

    private var caption: some View {
        HStack(spacing: 7) {
            if let appIcon {
                Image(nsImage: appIcon).resizable().frame(width: metrics.iconSize, height: metrics.iconSize)
                    .opacity(isDimmed ? 0.55 : 1)
            }
            VStack(alignment: .leading, spacing: 1) {
                // A large tile has one line; its picture and icon tell which window it is.
                Text(verbatim: metrics.isSmall || question != nil ? title : line ?? (call == .unread ? nil : callText) ?? title)
                    .font(.system(size: metrics.fontSize, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                if metrics.isSmall {
                    Group {
                        if question != nil {
                            Text(verbatim: information ?? "")
                        } else if let follow, mark == nil, follow.quietSince == nil {
                            time(of: follow)
                        } else if follow != nil || mark != nil && !isQuiet {
                            ticking { Text(verbatim: status(.narrow) ?? "") }
                        } else if let information {
                            Text(verbatim: information)
                        }
                    }
                    .font(.system(size: metrics.fontSize - 1, weight: .medium))
                    .foregroundStyle(ink.opacity(0.75))
                    .lineLimit(1)
                }
            }
            .opacity(metrics.isSmall || settings.alwaysShowTitles || isHovered || isFocused || isCalling || line != nil || question != nil ? 1 : 0)
            Spacer(minLength: 0)
            if isPlayingAudio { SoundBars(color: isFocused ? .white : .labelColor).frame(width: 15, height: 13) }
            if let badge { BadgeView(text: badge) }
            if !metrics.isSmall {
                Group {
                    if isAtWork, let mark, mark.endsMs != nil || mark.progress != nil {
                        ticking { Text(verbatim: Self.remaining(mark, .narrow).map { "~\($0)" } ?? Self.percent(mark) ?? "").monospacedDigit() }
                    } else if let follow, mark == nil || isAtWork {
                        time(of: follow)
                    }
                }
                .font(.system(size: metrics.fontSize - 1, weight: .semibold))
                .foregroundStyle(ink.opacity(0.8))
                .fixedSize()
            }
            if let group {
                Text(verbatim: group.count.formatted())
                    .font(.system(size: metrics.fontSize - 1, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ink.opacity(0.8))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 18)
                    .background(Capsule().fill(ink.opacity(0.14)))
            }
            // Not by colour alone.
            if let call, badge == nil {
                Image(systemName: Self.symbol(call)).font(.system(size: 12, weight: .bold)).foregroundStyle(ink)
            } else if isQuiet, badge == nil {
                Image(systemName: "bell").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink.opacity(0.6))
            }
        }
        .padding(.horizontal, 8)
        .opacity(isDimmed ? 0.8 : 1)
    }

    private var isAtWork: Bool { mark?.state == .working }

    /// What a linked app knows comes before what the pictures tell.
    private func status(_ width: Duration.UnitsFormatStyle.UnitWidth) -> String? {
        guard let mark else { return followText(width) ?? callText }
        switch mark.state {
        case .needs: return line ?? String(localized: "Needs you")
        case .done: return line ?? String(localized: "Done")
        case .watched: return nil
        case .working where mark.isPaused: return String(localized: "Paused")
        case .working:
            let rest = Self.remaining(mark, width).map { String(localized: "About \($0) left") } ?? Self.percent(mark)
            let known = [line, rest].compactMap { $0 }
            return known.isEmpty ? followText(width) ?? String(localized: "Working…") : known.joined(separator: " · ")
        }
    }

    /// Nil once the guess has passed: it was wrong, so it says nothing more.
    private static func remaining(_ mark: LinkMark, _ width: Duration.UnitsFormatStyle.UnitWidth) -> String? {
        guard let ends = mark.endsMs else { return nil }
        let seconds = Double(ends) / 1000 - Date().timeIntervalSince1970
        return seconds > 0 ? duration(Int(seconds), width, .up) : nil
    }

    private static func percent(_ mark: LinkMark) -> String? {
        mark.progress?.formatted(.percent.precision(.fractionLength(0)))
    }

    /// Keeps times up to date.
    private func ticking(@ViewBuilder _ text: @escaping () -> some View) -> some View {
        TimelineView(.periodic(from: follow?.quietSince ?? follow?.start ?? .now, by: 10)) { _ in text() }
    }

    private func time(of follow: Follow) -> some View {
        ticking {
            HStack(spacing: 4) {
                Image(systemName: "eye.fill").imageScale(.small)
                Text(verbatim: Self.elapsed(since: follow.quietSince ?? follow.start, .narrow)).monospacedDigit()
            }
        }
    }

    private func followText(_ width: Duration.UnitsFormatStyle.UnitWidth) -> String? {
        guard let follow else { return nil }
        if let quiet = follow.quietSince { return String(localized: "Quiet for \(Self.elapsed(since: quiet, width))") }
        return String(localized: "Following for \(Self.elapsed(since: follow.start, width))")
    }

    private static func elapsed(since start: Date, _ width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        duration(max(0, Int(Date().timeIntervalSince(start))), width, .down)
    }

    private static func duration(_ seconds: Int, _ width: Duration.UnitsFormatStyle.UnitWidth,
                                 _ rounded: FloatingPointRoundingRule) -> String {
        let tens = Int((Double(seconds) / 10).rounded(rounded)) * 10
        let units: Set<Duration.UnitsFormatStyle.Unit> = tens < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(tens < 60 ? tens : seconds)
            .formatted(.units(allowed: units, width: width, fractionalPart: .hide(rounded: rounded)))
    }

    private static func symbol(_ call: CallReason) -> String {
        switch call {
        case .needs, .unread: "bell.fill"
        case .asks: "questionmark.circle.fill"
        case .hangs: "exclamationmark.triangle.fill"
        case .done: "checkmark.circle.fill"
        case .quiet: "pause.circle.fill"
        }
    }

    /// Why it calls.
    private var callText: String? {
        switch call {
        case .needs: String(localized: "Needs you")
        case .asks: String(localized: "Asks something")
        case .hangs: String(localized: "Not responding")
        case .done: String(localized: "Done")
        case .quiet: String(localized: "Went quiet")
        case .unread: badge.flatMap { Int($0) }.map { String(localized: "\($0) unread") } ?? String(localized: "Unread")
        case nil: nil
        }
    }

    /// The most useful fact about the window, for small tiles.
    private var information: String? {
        if let callText { return callText }
        if window.isMinimized { return String(localized: "Minimized") }
        if let count = badge.flatMap({ Int($0) }) { return String(localized: "\(count) unread") }
        if isPlayingAudio { return String(localized: "Playing audio") }
        if let group, !isBusy { return group.isOpen || windowTitle == window.appName ? nil : windowTitle }
        if isFocused { return String(localized: "Active") }
        if isBusy { return String(localized: "Busy") }
        if settings.labelOtherDesktops, let label = SpaceChip.label(for: window.space) { return label.text }
        return title == window.appName ? nil : window.appName
    }

    @ViewBuilder
    private func content(_ size: CGSize) -> some View {
        if let image, !isFolded {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .blurred(14, if: isPrivate)
                .overlay {
                    if isPrivate {
                        Image(systemName: "lock.fill")
                            .font(.system(size: min(size.height * 0.25, 28)))
                            .foregroundStyle(.white.opacity(0.85))
                            .shadow(radius: 3)
                    }
                }
        } else {
            ZStack {
                Color.primary.opacity(0.08)
                // A question would cover half of it.
                if let appIcon, question == nil {
                    Image(nsImage: appIcon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: size.height * 0.45)
                }
            }
        }
    }

    private func activate() {
        PeekController.shared.hide()
        if window.isAppWithoutWindows {
            WindowActions.reopen(pid: window.pid)
            GnomonLink.shared.openedApp(mark)
            return
        }
        let minimizes = settings.minimizeOnFrontClick && isFocused && !window.isMinimized
        if !minimizes { WindowFocuser.focus(window) }
        Task {
            await WindowLoan.shared.end(keepInFront: window.id)
            if minimizes { WindowActions.minimize(window) }
        }
    }

    @ViewBuilder
    private var menu: some View {
        if window.isAppWithoutWindows {
            Button("Quit") { WindowActions.quitApp(pid: window.pid) }
        } else {
            fullMenu
        }
    }

    @ViewBuilder
    private var fullMenu: some View {
        Button("New Window") { WindowActions.newWindow(pid: window.pid) }
        if !window.bundleID.isEmpty {
            Button(settings.isPinned(window.bundleID) ? "Unpin from Panel" : "Pin to Panel") {
                settings.togglePinned(window.bundleID)
            }
        }
        if group == nil {
            Button(follow == nil ? "Follow" : "Stop Following") { WindowEngine.shared.toggleFollow(window) }
            windowMenu
        }
        if !window.bundleID.isEmpty {
            Button(isPrivate ? "Stop Blurring This App" : "Blur This App's Previews") { settings.togglePrivate(window.bundleID) }
            if settings.callForAttention {
                Button(settings.isSilent(window.bundleID) ? "Highlight This App" : "Stop Highlighting This App") { settings.toggleSilent(window.bundleID) }
            }
        }
        Divider()
        Button("Hide") { WindowActions.hideApp(pid: window.pid) }
        if group == nil { Button("Close Window") { WindowActions.close(window) } }
        Button("Quit") { WindowActions.quitApp(pid: window.pid) }
    }

    @ViewBuilder
    private var windowMenu: some View {
        Divider()
        Button("Rename…") { RenameDialog.run(for: window, current: customLabel) }
        Menu("Move & Resize") {
            ForEach(PlacementPreset.allCases, id: \.self) { placement in
                Button(placement.title) {
                    WorkspaceManager.shared.recordUndoPoint()
                    WindowActions.fill(window, frame: placement.frame(in: usableFrame, current: WindowActions.cocoaFrame(of: window)),
                                       restoreIfMinimized: true)
                }
            }
        }
        Button(LivePins.shared.isPinned(window) ? "Unpin Live Preview" : "Pin Live Preview") {
            LivePins.shared.toggle(window)
        }
        Button(window.isMinimized ? "Restore" : "Minimize") {
            if window.isMinimized { WindowFocuser.focus(window) } else { WindowActions.minimize(window) }
        }
    }
}

/// The lower edge of the next tile, under the tile of a folded group.
private struct NextInStack: View {
    private let height: CGFloat = 3.5

    var body: some View {
        RoundedRectangle(cornerRadius: Plate.corner, style: .continuous)
            .strokeBorder(.primary.opacity(0.35), lineWidth: 1.5)
            .padding(.horizontal, 7)
            .offset(y: height)
            .mask(alignment: .bottom) { Rectangle().frame(height: height).offset(y: height) }
    }
}

// MARK: - Pinned app

struct PinnedApp: Identifiable {
    let bundleID: String
    let name: String
    let icon: NSImage
    let url: URL?
    let isRunning: Bool
    var id: String { bundleID }

    /// Location, name and icon per bundle id: LaunchServices lookups, and the panel builds
    /// these on every redraw.
    @MainActor private static var details: [String: (url: URL, name: String, icon: NSImage)] = [:]

    @MainActor
    init?(bundleID: String) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        self.bundleID = bundleID
        isRunning = running != nil
        if let cached = Self.details[bundleID] {
            (url, name, icon) = (cached.url, cached.name, cached.icon)
            return
        }
        guard let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        self.url = url
        let fileName = FileManager.default.displayName(atPath: url.path)
        name = running?.localizedName ?? (fileName.hasSuffix(".app") ? String(fileName.dropLast(4)) : fileName)
        icon = running?.icon ?? NSWorkspace.shared.icon(forFile: url.path)
        Self.details[bundleID] = (url, name, icon)
    }
}

/// A pinned app without windows: its icon (with a dot while running); click to open.
struct PinnedTile: View {
    let app: PinnedApp
    let badge: String?
    let metrics: PanelMetrics

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var side: CGFloat { metrics.isSmall ? metrics.iconSize : min(max(metrics.tileWidth * 0.3, 40), 72).rounded() }

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                .overlay(alignment: .topTrailing) {
                    if let badge { BadgeView(text: badge).offset(x: 6, y: -6) }
                }
            Circle()
                .fill(app.isRunning ? .white.opacity(0.9) : .clear)
                .shadow(color: .black.opacity(0.6), radius: 1)
                .frame(width: 4, height: 4)
        }
        .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1)
        .animation(Motion.quick(reduceMotion), value: isHovered)
        .padding(4)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { WindowActions.launch(bundleID: app.bundleID) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let url = app.url else { return false }
            FileDrop.load(providers) { WindowActions.open($0, withApplicationAt: url) }
            return true
        }
        .contextMenu {
            Button("Unpin from Panel") { AppSettings.shared.togglePinned(app.bundleID) }
            if app.isRunning {
                Divider()
                Button("Quit") {
                    NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.terminate()
                }
            }
        }
        .help(app.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: app.name))
        .accessibilityValue(app.isRunning ? Text("Running") : Text(verbatim: ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { WindowActions.launch(bundleID: app.bundleID) }
    }
}

// MARK: - Small parts

extension PlacementPreset {
    var title: String {
        switch self {
        case .leftHalf: return String(localized: "Left Half")
        case .rightHalf: return String(localized: "Right Half")
        case .topHalf: return String(localized: "Top Half")
        case .bottomHalf: return String(localized: "Bottom Half")
        case .center: return String(localized: "Center")
        case .fill: return String(localized: "Fill Screen")
        }
    }
}

/// Speaker chip for an app that is playing sound.
struct AudioChip: View {
    var body: some View {
        Image(systemName: "speaker.wave.2.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.55)))
            .environment(\.colorScheme, .dark)
            .accessibilityLabel(Text("Playing audio"))
            .help("Playing audio")
    }
}

/// Red notification badge copied from the Dock.
struct BadgeView: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(Color(red: 0.85, green: 0.1, blue: 0.12)))
            .fixedSize()
    }
}

/// Frosted title label over the bottom of a tile.
struct TitlePill: View {
    let text: String
    var highlighted = false
    let fontSize: CGFloat

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(highlighted ? .yellow : .white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(.black.opacity(0.55)))
            .environment(\.colorScheme, .dark)
    }
}

/// "Desktop 2" / "Full Screen" chip for windows that are not on the current desktop.
struct SpaceChip: View {
    let text: String
    let systemImage: String

    static func label(for space: SpacePlacement) -> (text: String, symbol: String)? {
        switch space {
        case .current: return nil
        case .desktop(let number): return (String(localized: "Desktop \(number)"), "rectangle.on.rectangle")
        case .fullScreen: return (String(localized: "Full Screen"), "arrow.up.left.and.arrow.down.right")
        }
    }

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.55)))
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    /// Filters cost a render pass even when they change nothing (blur 0, saturation 1), so
    /// they are only added when they do something.
    @ViewBuilder
    func blurred(_ radius: CGFloat, if condition: Bool) -> some View {
        if condition { blur(radius: radius) } else { self }
    }

    /// Minimized windows: grey and faded.
    @ViewBuilder
    func dimmed(_ condition: Bool) -> some View {
        if condition { saturation(0).opacity(0.55) } else { self }
    }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// Asks for a custom label for a window.
@MainActor
enum RenameDialog {
    static func run(for window: DockWindow, current: String?) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Rename")
        alert.informativeText = String(localized: "Enter a name for this \(window.appName) window:")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Reset"))

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = current ?? window.displayTitle
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: WindowEngine.shared.setLabel(field.stringValue, for: window)
        case .alertThirdButtonReturn: WindowEngine.shared.setLabel(nil, for: window)
        default: break
        }
    }
}
