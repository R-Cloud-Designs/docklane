# Changelog

All notable changes to Docklane are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Settings → Appearance: the panel background can fill the whole screen edge instead of ending at
  the tiles; on the left and right the tiles then start at the top
- Live previews: a thumbnail follows its window about every second while the content changes and
  slows down to every 4 seconds while it stands still (was: every 30 seconds). Off in Low Power
  Mode, and can be turned off in Settings → Appearance
- Small tiles: the app icon, a short title and one line about the window (unread, playing audio,
  working, minimized) instead of a picture. Settings → Appearance and the menu bar, off by default
- Hovering a tile brings the real window beside the panel, ready to use, and puts it back when the
  pointer leaves it; the keyboard stays with the app in use until you click. Minimized windows and
  windows on another desktop still show a picture. Can be turned off in Settings → Behavior
- Tiles that call: an orange light runs around a tile, then a thin line stays, when its app gets something
  unread or when a window that was busy for a while comes to rest, until you open it. The tile says why.
  It also calls when a dialog waits for an answer or an app has not responded for ten seconds.
  A linked app can say that it watches a window or an app: then its word counts and not the picture. A
  call from the picture ends when the work goes on, and comes once in ten minutes at most. Not during
  calls; can be turned off in Settings → Appearance, or for one app in the menu of its tile
- Follow: choose it in the menu of a tile and a light travels along its edge while the window
  changes. When the window stays the same for 30 seconds its tile calls, and says how long it has
  been quiet; opening it then ends the follow
- Local link for Gnomon, off by default (`defaults write io.github.mertdurukan.docklane gnomonLink
  -bool YES`): another app of yours can list and focus windows, hear which ones you follow, and tell
  what goes on in them. The edge of a tile then fills with the real progress, and the tile shows the
  time left and calls when the work is done or needs you. Only apps signed with exactly Docklane's certificate, with
  the hardened runtime, can use the link; a build without a certificate lets nobody in. They never get the
  title of a private browser window, of one that Docklane is not sure of, or of a blurred app
- With "Open at login" on, macOS starts Docklane again after a crash, but not after three within five
  minutes. macOS says once that Docklane added a background item
- Pinned live previews come back where they were when Docklane starts again, for windows that are still open.
  Not after two crashes within five minutes
- The remembered layouts of your displays no longer keep window titles of browsers and blurred apps on disk
- Answer on the tile: a question of the linked app shows on the tile of its window with up to four
  buttons, and the click goes back to that app only. Clicks made by a program never answer. An app
  without windows gets a small tile at the start of the panel while it asks, has news or can be stopped.
  A mark of a window that is gone goes to its app. A question that the other app shows on the screen
  itself is only a small bell here. The words of a mark are hidden on tiles of blurred apps, and a
  task that waits because you use the mouse says "Paused"
- Where you were: when you come back after ten minutes or more, your last three windows show beside the
  panel for a moment; a click goes to one. Not during a call, while something plays or in full screen.
  Of a private browser window it names only the app.
  Can be turned off in Settings → Behavior
- Groups: windows of one app share a tile with their number. It opens when you hover over it and
  closes when the pointer leaves the panel; a click goes to the window of the app you used last.
  Can be turned off in Settings → Appearance

### Changed

- A pinned app opens with the first click while another app is in front, not with the second (macOS 15
  and later)
- A pinned live preview goes away while its own window is in use, and comes back when you leave it. It
  makes room for a window that the linked app works in, and goes back when the work is done
- Live previews show 15 pictures a second at most in Low Power Mode
- The large preview (was: one picture a second) and pinned live previews (was: 10) show the window in
  real time, also from another desktop, and always the whole window. Its tile stands still meanwhile
- The panel hides while its display shows a full-screen window; the keyboard shortcut still opens it
  there. Can be turned off in Settings → Behavior
- New look for the panel, light and dark: every tile has its icon and title under the picture, and
  the colour of its plate tells its state. The plate of the active window glides from tile to tile;
  minimized windows fold up to their title. Motion follows Reduce Motion
- Keep windows clear of the panel: a side you pull under the panel stops at the panel, a window
  tiled by macOS keeps its other side, and a window that spans the screen follows the panel's size.
  A double click on a title bar fills the room beside the panel, the next one brings the old size back
- A full-screen window sent to the Dock (C or M in the window switcher, Minimize in the panel)
  returns to full screen when it is restored, however it is restored

### Fixed

- A live preview goes back to real time after macOS ended its stream
- A live preview of a window that stands still is no longer drawn again and again
- The Stop on a tile takes a click also while the step above it changes every second
- One mark that Docklane cannot read no longer keeps the old marks of the linked app on the tiles
- Hovering a tile sometimes opened nothing until Docklane was restarted, when the end of a menu was missed
- A window put back under the panel within three seconds stayed there, and windows were moved
  while they were still being dragged
- Chrome and other apps with "enhanced user interface" on slid slowly to where Docklane put them
- Badges are matched by app instead of by name, so apps whose names differ from the Dock's show them
- The panel background left a wider gap at the screen edge than on its other side
- ⌥Tab to a desktop holding an app such as Spotify brought the app to the front but stayed on
  the desktop you were in: the app reports no focused window while its desktop is hidden, and
  the check took that as "not focused yet". The app being in front now counts, and Docklane
  opens it as the Dock does to go there
- Switching to a full-screen window of some apps (ChatGPT) made the app active but left the
  screen on the space you were in; Docklane now checks the window is in view and opens the app
  as the Dock does to go there
- Switching to a window sometimes did nothing: the app's lookup by process id could come back
  empty while the app was running, and the switch was dropped as if the app had quit
- Window and desktop switchers: releasing ⌘ (or ⌥) could switch to the card under the pointer
  instead of the selected one, because the panel opening under a resting pointer counted as a
  hover. Hover now selects only after the pointer moves
- Switching again within a moment of a switch could bring the previous window back, because the
  earlier switch's focus check pulled its own window over the new one
- Pinned live previews of blurred apps are blurred too
- Pinned live previews record nothing while the screen is locked or off, and start fresh after it
- Ending a drag of a pinned live preview no longer switches to its window
- Swapping the Show/Hide and navigation shortcuts no longer turns both off
- Choosing an app without windows that has just quit hands focus back to the app you were in
- Two windows with the same title and position on different desktops are both listed
- The desktop switcher goes to a desktop even when its most recent window is on every desktop
- Placement shortcuts pressed in quick succession step through ½, ⅓, ⅔ instead of repeating
- The desktop switcher scrolls when there are more desktops than fit on screen
- The window and desktop switchers can't be open at the same time
- Hung apps no longer slow every ⌘Tab: an app that didn't answer is left alone for 10 seconds
- Reordering tiles on one display's panel keeps the order on the others
- An auto-hidden panel reveals at the screen edge when the macOS Dock sits on the same edge
- Turning auto-hide off and on again hides the panel right away
- Turning the background on or off resizes the panel and keeps windows clear of it
- With "current desktop only", a pinned app whose windows are elsewhere keeps its launcher
- A saved layout restores scaled after a resolution change, even when the old frame still fits
- Unpinning a live preview while it starts no longer leaves its capture running

## [0.2.1] — 2026-10-11

### Added

- The window switcher also lists running apps that have no open window, like the macOS app
  switcher (Finder with every window closed, Xcode without a project, Keychain Access before its
  window opens), after the open windows and marked "No open windows". Choosing one opens the app
  as a click on its Dock icon would. Can be turned off in Settings → Behavior

## [0.2.0] — 2026-10-11

### Added

- Settings → About → Check for Updates: asks GitHub for the latest release number, only when you
  click it (no background checks), and offers the download page when a newer version exists.
  This is Docklane's only network request; the privacy notes in Settings and the README say so
- Settings → General says when macOS is waiting for approval to open Docklane at login (with a
  button to Login Items) and when Docklane runs from outside the Applications folder
- Settings → About → Copy Diagnostic Info: version, macOS, Mac model, permissions, missing
  system interfaces, displays, window and capture counts, main settings and the login item state,
  for a bug report — no window titles or app names. A bug report form on GitHub asks for it
- Saved window layouts can be renamed, updated with the current windows and deleted (with a
  confirmation) from a menu on each layout. Opening a layout that comes back only in part says
  what is missing ("Not installed on this Mac: …", "Opened no window to put back: …") instead of
  failing silently
- Pin App and Add App buttons (Settings → Apps) pin an app or blur its previews without the
  right-click menu: running apps, or any app from the Applications folder
- Saving a layout without a name or without open windows says why instead of a greyed-out button;
  ⌘Tab as the window switcher shortcut notes that it replaces the macOS app switcher
- C in the window switcher sends the whole app to the Dock: every window of the selected app is
  minimized (full-screen windows leave full screen first). H (hide) is gone. The hint names both
  minimize keys by what they act on: "C send app to Dock", "M minimize window"
- Live pins: Pin Live Preview (panel menu) keeps a live, always-on-top copy of a window on every
  desktop (10 frames a second; once a second for a window on another desktop), up to four
- Automatic window placement (Settings → Window Layouts): new windows of an app are placed as
  soon as they open (left / right / top / bottom half, center, fill); windows open when Docklane
  starts are left alone
- Arrange the front window from the keyboard: ⌃⌥←/→/↑/↓ halves, pressing again cycles to a
  third and two thirds; ⌃⌥↩ fill, ⌃⌥C center, ⌃⌥⌘←/→ to the other display (same place, scaled).
  Respects the strip a pinned panel keeps clear; ⌃⌥Z undoes; can be turned off
- Window memory. Window layouts get a shortcut each (⌃⌥⌘1–9), remember which display every
  window was on (and where on it, so they fit another resolution or the laptop screen), wait
  for apps they open to show their windows, and can hide every other app. Docklane also
  remembers the layout of each set of displays and puts windows back when a display is
  connected or disconnected. ⌃⌥Z undoes the last arrangement (a layout, a display change,
  Move & Resize or a keyboard shortcut). Moving windows to another desktop is not possible on current macOS
- Desktop switcher on ⌥Tab: every desktop and full-screen space as a miniature (wallpaper
  with its windows where they are, or the full-screen app), in Mission Control order. Hold ⌥,
  Tab to move, release to go; 1–9 jump straight to one. The first press selects the desktop
  used last, so a quick ⌥Tab toggles between two. Docklane lands on the window last used
  there; an empty desktop is reached with your own Mission Control shortcut (⌃1… or ⌃←/⌃→).
  ⌃⌥Tab when the window switcher uses ⌥Tab; can be turned off in Settings
- ⌘` / ⌘⇧` move through the switcher and ⌘. cancels it, as in the system switcher

### Changed

- New tagline: "Every open window, at a glance." with "See your windows, switch between them and
  keep your layout." in About, the welcome window and the README
- Clearer wording everywhere, one term per thing: Workspaces are now Window Layouts (they
  save and restore window positions; they don't create desktops), "Keep in Dock" is Pin to Panel
  (the macOS Dock is not involved), "Hide Preview" is Blur This App's Previews (previews are
  blurred, per app), "Reset tile order" is Reset Panel Order (now asks first, since it can't be
  undone), App rules are Automatic window placement, and the keyboard placement shortcuts are
  listed one per line. Settings explain what each permission is used for and what stays on the
  Mac; options whose effect wasn't obvious (panel background, desktop labels) have a one-line
  description. All 11 languages updated
- Lighter on the system: no rescan of every app on each focus change while nothing of Docklane
  is on screen, the Space-change scan waits until the slide is over, hot keys and pointer
  monitors are no longer rebuilt on every Space change, the minimized check only asks apps
  with an off-screen window, the audio check runs every 5 s instead of on each scan, app icons
  are cached instead of looked up on every redraw, and the panel and switchers appear first
  and update right after. The large preview is captured at the size it is shown and redrawn
  only when the window changed. Title, desktop and audio labels use a plain dark fill instead
  of a live blur. Idle wake-ups dropped from about one a second to almost none
- Thumbnails are taken only when needed: never while nobody looks (not at start, not for new
  windows, focus or desktop changes); when the panel or a switcher appears, only those older
  than 30 s are taken again, and every 30 s while it stays open. Single frames come from the
  WindowServer (half the CPU of ScreenCaptureKit, measured). macOS shows the purple screen
  recording indicator for any capture; it now lights only for ~6 s after you use the panel
- No animation anywhere: hovering a tile enlarges it instantly (it used to ease in over 0.12 s)
- Lower background load: audio and Dock badges are read only while the panel or a switcher is
  on screen, the safety-net scan runs every 6 s instead of 2 s when nobody looks, focus changes
  no longer capture thumbnails in the background, and pointer movement away from the panel does
  no work. Measured over 15 s: 63 → 16 ms in scans, 42 → 0 ms audio, 13 → 0 ms badges,
  66 → 0 ms drawing, 15 → 1 ms pointer handling
- Minimizing a full-screen window is faster (0.66 → 0.47 s)
- The window and desktop switchers look like the panel: Liquid Glass on macOS 26 (frosted
  before), cards filled by the live thumbnail with the app icon on the corner and the title in a
  pill, a glowing ring for the selection, and a quieter key hint with the keys in bold
- Tiles sit 4 pt from the screen edge, like the Dock (was 16 pt); the far side keeps room
  for shadows, and the app icon's overhang is kept clear on the left and bottom edges
- In a full-screen space, where the menu bar is hidden, a top panel sits at the very top of
  the screen instead of below the empty menu bar area
- Search in the window switcher is now ⌘F (press F while holding ⌘), the macOS Find
  shortcut, on every keyboard layout; "/" still works
- The window switcher is only as wide as its cards, centred, with no empty columns
- The switcher's keyboard hint wraps to up to four lines, breaking only between shortcuts
- Releases are signed with a Developer ID and notarized by Apple (v0.1.0 was replaced with a
  notarized build too): no Open Anyway step

### Fixed

- An app that stops responding keeps its minimized windows marked as minimized instead of them
  moving around the panel; a window whose image can't be taken is not retried for 10 s, and a
  window already being captured is not captured twice
- Window switcher in long languages: the hint may take a fourth line (Russian lost its last key
  with a single window), the search placeholder stays on one line, and in Arabic every key stays
  next to its label
- Several displays: moving the pointer across the edge two displays share no longer reveals the
  panel on that edge, and the large preview no longer closes on every pointer move because the
  other display's panel is hidden
- A tile dragged out of the panel or cancelled with Esc no longer stays faded, and Finder files
  can be dropped on a tile again afterwards
- The same shortcut chosen for both panel shortcuts, or one taken by another app, is explained
  in Settings instead of silently doing nothing; ⌃⌥Space notes its clash with input sources
- The keyboard navigation shortcut (⌃⌥K) closes navigation when pressed again, and navigation
  ends by itself if macOS doesn't let Docklane take the keyboard
- Dragging the Size slider with the panel always visible moves windows out of the way once,
  when the slider stops, not at every step
- No crash in the window switcher while displays reconfigure and no screen is listed
- The large preview no longer opens over a window's context menu: a right-click closes it and it
  stays closed until the menu is gone
- Menu bar popover: "Panel position" sits above its control like "Panel size", so longer
  translations don't wrap
- Windows of an app that had just launched could take several seconds to appear when the app
  wasn't ready for Accessibility yet; Docklane now retries subscribing after 0.5, 1 and 2 s
- A permission turned off while Docklane runs (in System Settings or by a macOS update) no
  longer fails silently: the menu bar icon gets a dot, the menu bar popover says which
  permission is off and what stops working, with a button to System Settings. Without
  Accessibility the ⌘Tab / ⌥Tab taps are removed so the system switcher works; without Screen
  Recording no captures are attempted. When a permission comes back Docklane picks up again
  (and offers a restart for Screen Recording). Settings → General shows the live state
- Saved data is never lost to a read error: layouts, display layouts, app rules and the panel
  order that can't be read (damaged, or written by a newer Docklane) are kept as a dated backup
  in Docklane's settings before it starts over, and one damaged layout or rule no longer drops
  the others. The manual panel order and window names are cleared after a restart or new login,
  when window numbers point at other windows
- M in the window switcher (and Minimize in the panel menu) works on full-screen windows:
  they leave full screen first, then go to the Dock (macOS won't minimize them directly)
- A panel on the top edge opens every time the pointer is pushed to the top: the topmost
  pixels above the panel count too (the thin strip below the menu bar was easy to skip),
  after a 0.15 s pause so menus stay usable
- An app that stopped responding no longer freezes Docklane: focusing one of its windows
  gives up within half a second (measured 0.52 s) and app notifications use a short timeout
- The window switcher no longer gets stuck open when the ⌘ release is missed; it checks the
  key itself while open
- Q/C/W/M in the switcher only act while ⌘ is held; a key typed after a missed release
  switches and goes to the app instead of quitting or closing something
- Switcher shortcuts follow the keyboard layout: Q/C/W/M are the real letters on AZERTY,
  Turkish F, Dvorak and while a Cyrillic layout is on
- Clicking another app while searching closes the switcher instead of keeping the keyboard
- Focusing and quitting from the switcher run after the key event is released to the system
- One ⌘Tab press now selects the next app; the window you are in is always first and is
  read live when the switcher opens
- Clicking a window sometimes brought only its app forward instead of that exact window;
  focus is now checked and retried once
- Clicking a window of a hidden app (⌘H) now unhides the app
- Choosing a window whose app has quit hands focus back instead of leaving it on Docklane
- Closed windows that the system still reports on no desktop no longer show as ghost tiles
- Windows with the same title (two "New Incognito Tab", two Terminal windows) on another
  desktop are no longer merged into one tile
- A window assigned to all desktops counts as being on the current one
- Thumbnails of apps that quit are released (memory no longer grows over time)
- Thumbnails are captured only as large as a tile or switcher card shows them, and
  CoreGraphics no longer keeps converted copies: memory stays flat after hundreds of windows
- `Scripts/build-app.sh` stops instead of installing an ad-hoc signed copy when the signing
  identity is missing (that broke permissions); `ADHOC=1` allows it

## [0.1.0] — 2026-10-11

First version.

### Added

- Edge panel with live thumbnails of every window on every desktop, including full-screen spaces;
  click to focus that exact window
- Keep apps in the panel, group by app, drag to reorder, rename windows, drop files on a thumbnail
- Dock badges, audio chip, desktop / full-screen chip, focus ring, dimmed minimized windows
- Right-click menu with New Window, Arrange (halves, center, fill), Minimize / Restore, Hide,
  Close, Quit
- Left, top, bottom or right edge, size slider, optional background, one panel per display
- Auto-hide, or keep the panel visible and move windows out of its way
- Large live preview on hover, "only this desktop" filter, keyboard navigation (⌃⌥K) and a
  show/hide shortcut (⌃⌥D)
- ⌘Tab (or ⌥Tab) window switcher in most-recently-used order with `/` search and Q / H / W / M
  actions
- Workspaces: save and restore the set of open windows
- Privacy blur, menu bar quick controls, launch at login, onboarding for permissions
- 11 languages with an in-app language choice: English, Chinese (Simplified), Hindi, Spanish,
  Arabic, French, Bengali, Portuguese, Russian, Indonesian and Turkish
- App icon and a matching menu bar glyph

[Unreleased]: https://github.com/mertdurukan/docklane/compare/v0.2.1...HEAD
[0.2.1]: https://github.com/mertdurukan/docklane/releases/tag/v0.2.1
[0.2.0]: https://github.com/mertdurukan/docklane/releases/tag/v0.2.0
[0.1.0]: https://github.com/mertdurukan/docklane/releases/tag/v0.1.0
