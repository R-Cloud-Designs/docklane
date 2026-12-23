import AppKit
import DocklaneCore
import SwiftUI

// MARK: - Window tile

/// One window: a floating live thumbnail at the window's aspect ratio with the app icon on
/// its corner, title on hover, focus ring, badge and desktop label.
struct WindowTile: View {
    let window: DockWindow
    let image: NSImage?
    let customLabel: String?
    let isFocused: Bool
    var isKeyboardSelected = false
    /// Has news: larger, with an orange ring and a bell, until the window is opened.
    var isCalling = false
    let badge: String?
    var isPlayingAudio = false
    let metrics: PanelMetrics
    let edge: PanelEdge
    /// Screen area outside the panel, for "Fill Screen".
    let usableFrame: CGRect

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var settings: AppSettings { .shared }

    private let corner: CGFloat = 10
    private var appIcon: NSImage? { AppIcons.icon(for: window.pid) }
    private var title: String { customLabel ?? window.displayTitle }
    private var isPrivate: Bool { settings.isPrivate(window.bundleID) }

    var body: some View {
        let restingSize = metrics.tileSize(imageSize: image?.size, edge: edge)
        let size = isCalling ? PanelMetrics.callingSize(restingSize, edge: edge) : restingSize
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)

        content(size)
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(isHovered ? 0.4 : 0.16), lineWidth: 0.5))
            .overlay {
                if isKeyboardSelected {
                    shape.strokeBorder(.white, lineWidth: 3)
                        .shadow(color: .white.opacity(0.8), radius: 8)
                } else if isFocused {
                    shape.strokeBorder(Color.accentColor, lineWidth: 4)
                        .shadow(color: Color.accentColor.opacity(0.8), radius: 8)
                } else if isCalling {
                    shape.strokeBorder(.orange, lineWidth: 4)
                        .shadow(color: .orange.opacity(0.8), radius: 8)
                }
            }
            .overlay(alignment: .bottom) {
                if isHovered || settings.alwaysShowTitles {
                    TitlePill(text: title, highlighted: customLabel != nil, isActive: isFocused,
                              fontSize: metrics.fontSize)
                        .padding(.leading, metrics.iconSize * 0.55)
                        .padding([.horizontal, .bottom], 8)
                }
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    if isCalling { BellChip() }
                    if settings.labelOtherDesktops, let label = SpaceChip.label(for: window.space) {
                        SpaceChip(text: label.text, systemImage: label.symbol)
                    }
                    if isPlayingAudio {
                        AudioChip()
                    }
                }
                .padding(6)
            }
            .shadow(color: .black.opacity(isHovered ? 0.55 : 0.4), radius: isHovered ? 14 : 9, y: 4)
            .overlay(alignment: .bottomLeading) {
                if let appIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: metrics.iconSize, height: metrics.iconSize)
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                        .offset(x: -metrics.iconSize * 0.25, y: metrics.iconSize * 0.25)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge { BadgeView(text: badge) }
            }
            .dimmed(window.isMinimized && !isCalling)
            .animation(reduceMotion ? nil : .snappy, value: isCalling)
            .scaleEffect(isHovered && !reduceMotion ? 1.03 : 1)
            // No margin toward the screen edge (the panel's minimal edge gap is the distance),
            // except inside a background, so tiles don't touch its border.
            .padding(edge.insets(PanelMetrics.tileInset, edgeSide: settings.showBackground ? PanelMetrics.tileInset : 0))
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
                if hovering { PeekController.shared.hoverBegan(window) } else { PeekController.shared.hoverEnded(window) }
            }
            .onTapGesture(perform: activate)
            .contextMenu { menu }
            .help(title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: window.title.isEmpty ? window.appName : "\(window.appName), \(title)"))
            .accessibilityValue(isCalling ? Text("Needs attention")
                : window.isMinimized ? Text("Minimized") : (isFocused ? Text("Active") : Text(verbatim: "")))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, activate)
    }

    @ViewBuilder
    private func content(_ size: CGSize) -> some View {
        if let image {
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
                VisualEffectView(material: .hudWindow)
                if let appIcon {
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
        if settings.minimizeOnFrontClick && isFocused && !window.isMinimized {
            WindowActions.minimize(window)
        } else {
            WindowFocuser.focus(window)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("New Window") { WindowActions.newWindow(pid: window.pid) }
        if !window.bundleID.isEmpty {
            Button(settings.isPinned(window.bundleID) ? "Unpin from Panel" : "Pin to Panel") {
                settings.togglePinned(window.bundleID)
            }
        }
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
        if !window.bundleID.isEmpty {
            Button(isPrivate ? "Stop Blurring This App" : "Blur This App's Previews") { settings.togglePrivate(window.bundleID) }
        }
        Button(window.isMinimized ? "Restore" : "Minimize") {
            if window.isMinimized { WindowFocuser.focus(window) } else { WindowActions.minimize(window) }
        }
        Divider()
        Button("Hide") { WindowActions.hideApp(pid: window.pid) }
        Button("Close Window") { WindowActions.close(window) }
        Button("Quit") { WindowActions.quitApp(pid: window.pid) }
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

    private var side: CGFloat { min(max(metrics.tileWidth * 0.3, 40), 72).rounded() }

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                .overlay(alignment: .topTrailing) {
                    if let badge { BadgeView(text: badge) }
                }
            Circle()
                .fill(app.isRunning ? .white.opacity(0.9) : .clear)
                .shadow(color: .black.opacity(0.6), radius: 1)
                .frame(width: 4, height: 4)
        }
        .scaleEffect(isHovered && !reduceMotion ? 1.06 : 1)
        .padding(PanelMetrics.tileInset / 2)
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

/// Bell chip on a tile that calls for attention.
struct BellChip: View {
    var body: some View {
        Image(systemName: "bell.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.black)
            .padding(6)
            .background(Circle().fill(.orange))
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
            .background(Capsule().fill(.red))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .offset(x: 6, y: -6)
    }
}

/// Frosted title label over the bottom of a tile.
struct TitlePill: View {
    let text: String
    var highlighted = false
    /// The focused window's title: filled with the selection colour.
    var isActive = false
    let fontSize: CGFloat

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(highlighted && !isActive ? .yellow : .white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(isActive ? Color(nsColor: .selectedContentBackgroundColor) : .black.opacity(0.55)))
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
