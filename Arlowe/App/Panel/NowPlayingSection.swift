import AppKit
import SwiftUI

/// The panel's "Currently Playing" section: one small player per app that is playing or paused. Hidden when nothing is.
/// Spotify and Music come first, from `MediaSessionManager`, which the panel polls while it's open. Below them the
/// other apps, from `SystemPlayers`, if the user turned that on.
///
/// Each player: artwork (with the player's icon on its corner) on the left; title, artist, the ⏮ ⏯ ⏭ buttons and
/// the progress bar on the right. Clicking or dragging the bar seeks.
struct NowPlayingSection: View {
    let media: MediaSessionManager
    /// The other apps' players, already without the ones shown elsewhere (`AppModel.shownSystemPlayers`).
    let otherPlayers: [SystemPlayers.Player]
    /// Where those come from: their covers, and where their buttons go.
    let systemPlayers: SystemPlayers

    /// Whether the players are hidden (the heading was clicked). Remembered; see `Collapsible`.
    @State private var isCollapsed = Collapsible.isCollapsed(.nowPlaying)

    /// Each player's text column height, by `heightKey` or bundle ID, as last measured.
    @State private var columnHeights: [String: CGFloat] = [:]

    /// One cover size for every player: the tallest text column's height. A track without an artist or without a
    /// length has a shorter column; its cover stays as large as the others, and the row grows to fit it. 64 until
    /// the first layout measures the columns.
    private var coverSize: CGFloat {
        let keys = media.sessions.map(\.bundleID) + otherPlayers.map(Self.heightKey)
        return keys.compactMap { columnHeights[$0] }.max() ?? 64
    }

    private var count: Int { media.sessions.count + otherPlayers.count }

    /// Two other players can have the same bundle ID, so theirs is the process.
    private static func heightKey(_ player: SystemPlayers.Player) -> String { "pid \(player.pid)" }

    var body: some View {
        if count > 0 || !media.notAllowed.isEmpty {
            // Spacing 0, with the 8 pt gaps as padding on the parts below the heading (see `CollapsibleContent`).
            VStack(alignment: .leading, spacing: 0) {
                PlayersHeading(title: "Currently Playing", count: count, isCollapsed: $isCollapsed)
                CollapsibleContent(isCollapsed: isCollapsed || count == 0) {
                    players
                }
                ForEach(media.notAllowed.sorted(), id: \.self) { bundleID in
                    let name = Self.appName(bundleID)
                    Notice(title: "Arlowe Audio Router isn't allowed to control \(name)",
                           detail: "Turn on \(name) under Arlowe Audio Router in Automation settings.") {
                        Button("Open Automation Settings…") { Self.openAutomationSettings() }
                    }
                    .padding(.top, 8)
                }
            }
            .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .nowPlaying) }
        }
    }

    /// The players in one bordered box, a divider between each two. Each player has the same 10 pt on all four
    /// sides, and the dividers sit right between them. The notices stay outside the box: they aren't players.
    private var players: some View {
        VStack(spacing: 0) {
            ForEach(Array(media.sessions.enumerated()), id: \.element.id) { index, session in
                if index > 0 {
                    Divider()
                }
                NowPlayingRow(session: session, artwork: media.artwork[session.bundleID],
                              openLabel: "open \(Self.appName(session.bundleID))", coverSize: coverSize,
                              onColumnHeight: { columnHeights[session.bundleID] = $0 },
                              onOpen: { Self.openApp(session.bundleID) }) { command in
                    Task { await media.send(command, to: session.bundleID) }
                } onSeek: { position in
                    Task { await media.seek(to: position, in: session.bundleID) }
                }
                .padding(10)
            }
            ForEach(Array(otherPlayers.enumerated()), id: \.element.id) { index, player in
                if index > 0 || !media.sessions.isEmpty {
                    Divider()
                }
                let session = MediaSession(systemPlayer: player)
                NowPlayingRow(session: session, artwork: systemPlayers.artwork[player.id],
                              openLabel: "open \(Self.appName(session.bundleID))", coverSize: coverSize,
                              onColumnHeight: { columnHeights[Self.heightKey(player)] = $0 },
                              onOpen: { Self.openApp(session.bundleID) },
                              onCommand: { systemPlayers.send($0, to: player.id) },
                              onSeek: { systemPlayers.seek(to: $0, in: player.id) },
                              canPrevious: player.canPrevious, canNext: player.canNext, canSeek: player.canSeek,
                              skipBackward: player.skipBackward, skipForward: player.skipForward,
                              onSkip: { systemPlayers.skip($0, in: player.id) })
                    .padding(10)
            }
        }
        .playersBox()
    }

    /// The app's name as Finder shows it ("Spotify", "Music"); the bundle ID if it isn't installed.
    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
    }

    /// Brings the player to the front, as clicking it in the Dock does: its window comes back if it was closed. Only
    /// players that are running have a row, so this never launches one. The panel closes as the player activates.
    static func openApp(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// System Settings › Privacy & Security › Automation, where "Arlowe Audio Router → Spotify" is switched on or off.
    static func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// A players section's title: "Currently Playing", or a browser's name. Clickable along its whole width to hide or
/// show the players. Collapsed, a badge counts them (paused ones too), and the chevron points right instead of down.
struct PlayersHeading: View {
    let title: String
    let count: Int
    @Binding var isCollapsed: Bool

    var body: some View {
        Button {
            // Animates everything the toggle changes: the players' slide, the chevron, the badge.
            withAnimation(Collapsible.animation) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                SectionTitle(title)
                if isCollapsed, count > 0 {
                    Badge("\(count)")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
            }
            .contentShape(Rectangle())  // the empty middle of the row is clickable too
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show the players" : "Hide the players")
        .accessibilityLabel(title)
        .accessibilityValue(isCollapsed ? "collapsed, \(count) playing" : "expanded")
    }
}

extension View {
    /// The players' bordered box. Each player has 10 pt on all four sides, with a divider between each two.
    func playersBox() -> some View {
        overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator)
        }
    }
}

/// One player: artwork with the app's icon on its corner, then title, artist, the buttons and the progress bar.
/// Clicking the artwork, the title or the artist opens the player (`onOpen`). Used by Currently Playing and by the
/// browser sections (a tab is a player too; see `BrowserSection`).
struct NowPlayingRow: View {
    let session: MediaSession
    let artwork: NSImage?
    /// What clicking the cover, title or artist does, for the tooltip: "open Spotify", "show this tab in Google Chrome".
    let openLabel: String
    /// The cover's width and height: the tallest text column of all players (see `NowPlayingSection.coverSize`), so
    /// the cover fills the row and the space around it is the row's padding on every side.
    let coverSize: CGFloat
    /// Reports this row's text column height, for `coverSize`.
    let onColumnHeight: (CGFloat) -> Void
    let onOpen: () -> Void
    let onCommand: (MediaCommand) -> Void
    let onSeek: (TimeInterval) -> Void
    /// Whether ⏮ and ⏭ do anything. A web page without a playlist has neither: the buttons are greyed out.
    var canPrevious = true
    var canNext = true
    /// Whether the progress bar can be clicked or dragged. A page may not allow seeking (an ad, some live streams).
    var canSeek = true
    /// A muted browser tab: a crossed-out speaker after the title. It's "playing", but nothing is heard.
    var isMuted = false
    /// How many seconds the player's skip buttons go; nil: it has none, and no button is shown. Podcast apps have them.
    var skipBackward: TimeInterval?
    var skipForward: TimeInterval?
    /// Seconds to skip, negative for back.
    var onSkip: (TimeInterval) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 10) {
            cover
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                // Sticking out over the corner, into the padding: the cover keeps its even spacing, only the small
                // icon comes closer to the border.
                .overlay(alignment: .bottomTrailing) {
                    AppIcon(bundleID: session.bundleID)
                        .frame(width: 18, height: 18)
                        .offset(x: 5, y: 5)
                }
                .opensPlayer(onOpen, help: openHelp)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(verbatim: session.title.isEmpty ? "Unknown Track" : session.title)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if isMuted {
                            Image(systemName: "speaker.slash.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .help("The tab is muted")
                                .accessibilityLabel("Muted")
                        }
                    }
                    if !session.artist.isEmpty {
                        Text(verbatim: session.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                // The full width of the column, not just the text: a short title is still easy to hit.
                .frame(maxWidth: .infinity, alignment: .leading)
                .opensPlayer(onOpen, help: openHelp)
                controls.padding(.top, 2)
                if session.duration != nil {
                    ProgressRow(session: session, canSeek: canSeek, onSeek: onSeek)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onColumnHeight($0) }
            Spacer(minLength: 0)
        }
    }

    /// The tooltip on the artwork, title and artist: the album, if known, and what a click does.
    private var openHelp: String {
        session.album.isEmpty ? openLabel.prefix(1).uppercased() + openLabel.dropFirst() : "\(session.album)\nClick to \(openLabel)"
    }

    /// ⏮ ⏯ ⏭, centred under the text, with the skip buttons on either side of ⏯ if the player has them. Play/pause shows what a click will do: ▶ while paused, ⏸ while playing.
    private var controls: some View {
        HStack(spacing: skipBackward == nil && skipForward == nil ? 18 : 10) {
            button(.previous, symbol: "backward.fill", label: "Previous", isEnabled: canPrevious)
            if let skipBackward {
                button(symbol: Self.skipSymbol("gobackward", seconds: skipBackward),
                       label: "Back \(Int(skipBackward)) Seconds") { onSkip(-skipBackward) }
            }
            if session.state == .playing {
                button(.playPause, symbol: "pause.fill", label: "Pause").font(.title2)
            } else {
                button(.playPause, symbol: "play.fill", label: "Play").font(.title2)
            }
            if let skipForward {
                button(symbol: Self.skipSymbol("goforward", seconds: skipForward),
                       label: "Forward \(Int(skipForward)) Seconds") { onSkip(skipForward) }
            }
            button(.next, symbol: "forward.fill", label: "Next", isEnabled: canNext)
        }
        .frame(maxWidth: .infinity)
    }

    private func button(_ command: MediaCommand, symbol: String, label: String, isEnabled: Bool = true) -> some View {
        button(symbol: symbol, label: label, isEnabled: isEnabled) { onCommand(command) }
    }

    /// The round arrow with the seconds in it, for the lengths SF Symbols has; else the plain arrow.
    static func skipSymbol(_ arrow: String, seconds: TimeInterval) -> String {
        [5, 10, 15, 30, 45, 60, 75, 90].contains(seconds) ? "\(arrow).\(Int(seconds))" : arrow
    }

    private func button(symbol: String, label: String, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 20)
                .contentShape(Rectangle())  // the whole frame is clickable, not just the glyph
        }
        .buttonStyle(.borderless)
        // Greyed out by hand: the explicit style would otherwise keep a disabled button looking enabled.
        .foregroundStyle(isEnabled ? HierarchicalShapeStyle.primary : .tertiary)
        .disabled(!isEnabled)
        .help(label)
        .accessibilityLabel(label)
    }

    /// The artwork, or a note symbol while it loads or when the track has none.
    @ViewBuilder private var cover: some View {
        if let artwork {
            Image(nsImage: artwork).resizable().scaledToFill()
        } else {
            ZStack {
                Rectangle().fill(.quaternary)
                Image(systemName: "music.note").font(.title3).foregroundStyle(.secondary)
            }
        }
    }
}

/// Elapsed time, the bar, time left: "1:23 ━━━━━━──── -2:10". Moves by itself while playing: `TimelineView`
/// redraws it twice a second from the position last read (`MediaSession.position(at:)`), between the once-a-second
/// reads. Paused, the timeline stops and nothing redraws.
///
/// **Seeking.** Click the bar, or drag along it. While dragging, the bar and both times follow the mouse (the
/// player isn't touched yet); letting go seeks once, there. A click is a drag that didn't move.
///
/// After letting go, the bar stays where it was dropped until the player confirms: the seek and the refresh after
/// it take a moment, and showing the old position meanwhile would make the bar jump back and forth. The confirmation
/// is the session changing (a seek always does, see `MediaSessionManager.seek`). If it never comes (the seek
/// failed), the bar goes back to the player's position after 1.5 s.
private struct ProgressRow: View {
    let session: MediaSession
    /// false: the bar only shows where the track is; clicks and hovering do nothing.
    let canSeek: Bool
    let onSeek: (TimeInterval) -> Void

    /// Where the drag is, or where it was dropped until the player confirms; nil otherwise.
    @State private var dragFraction: Double?
    @State private var isDragging = false
    /// When the last drag was dropped: restarts the 1.5 s fallback.
    @State private var droppedAt: Date?

    var body: some View {
        // Paused while dragging too: the drag sets the position, the clock doesn't.
        TimelineView(.animation(minimumInterval: 0.5, paused: session.state != .playing || dragFraction != nil)) { context in
            let duration = session.duration ?? 0
            let elapsed = dragFraction.map { $0 * duration } ?? session.position(at: context.date) ?? 0
            HStack(spacing: 6) {
                time(NowPlayingSection.formatTime(elapsed))
                ProgressBar(fraction: duration > 0 ? elapsed / duration : 0, isDragging: isDragging) { fraction in
                    isDragging = true
                    dragFraction = fraction
                } onRelease: { fraction in
                    isDragging = false
                    dragFraction = fraction
                    droppedAt = .now
                    onSeek(fraction * duration)
                }
                .allowsHitTesting(canSeek)
                // Rounded up, as Music does: a 3:00 track starts at 0:00 and -3:00, not -2:59.
                time("-" + NowPlayingSection.formatTime(max(duration - elapsed, 0).rounded(.up)))
            }
        }
        .onChange(of: session) {
            if !isDragging { dragFraction = nil }  // the player confirmed (or moved on); show it again
        }
        .task(id: droppedAt) {
            guard droppedAt != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            // Cancelled when another drag is dropped: that one starts its own 1.5 s.
            if !Task.isCancelled, !isDragging { dragFraction = nil }
        }
    }

    private func time(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption2)
            .monospacedDigit()  // equal-width digits: the labels don't wobble as they count
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// A thin rounded bar, filled to `fraction` (0…1). Pressing anywhere on it and dragging calls `onDrag` with the
/// mouse's fraction along the bar as it moves, and `onRelease` once when let go; a click is a press and release in
/// one place. The press area is taller than the bar (a 4 pt line is hard to hit). The bar thickens while the mouse
/// is over it, to show it can be clicked, and stays thick while dragging, even when the mouse wanders off it.
private struct ProgressBar: View {
    let fraction: Double
    let isDragging: Bool
    let onDrag: (Double) -> Void
    let onRelease: (Double) -> Void
    @State private var isHovering = false

    private var isActive: Bool { isHovering || isDragging }

    var body: some View {
        GeometryReader { geometry in
            let fractionAt = { (x: CGFloat) in NowPlayingSection.seekFraction(x: x, width: geometry.size.width) }
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(isActive ? HierarchicalShapeStyle.primary : .secondary)
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
            .frame(height: isActive ? 6 : 4)
            .frame(maxHeight: .infinity)  // the bar centred in the taller press area
            .contentShape(Rectangle())    // presses anywhere in that area count, not just on the bar
            // minimumDistance 0: the press itself already seeks (a click), no need to move first.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in onDrag(fractionAt(drag.location.x)) }
                    .onEnded { drag in onRelease(fractionAt(drag.location.x)) }
            )
        }
        .frame(height: 14)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isActive)
    }
}

extension NowPlayingSection {
    /// Where a click `x` points from the bar's left edge lands, as a fraction of a bar `width` wide: 0…1, clicks
    /// on the rounded ends included.
    nonisolated static func seekFraction(x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(max(Double(x / width), 0), 1)
    }

    /// "0:07", "3:45", "1:02:09": minutes and seconds, hours only when needed. Whole seconds, rounded down, so
    /// the elapsed time ticks over when a second has really passed. Clamps to 99:59:59 and treats non-finite
    /// values as 0 — a page that publishes `1e20` or `.infinity` as a duration must not trap `Int(_:)` here
    /// and terminate the app (CWE-681).
    nonisolated static func formatTime(_ seconds: TimeInterval) -> String {
        let safe = seconds.isFinite ? min(max(seconds, 0), 359_999) : 0  // 99:59:59 fits any human-length media
        let total = Int(safe.rounded(.down))
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

private extension View {
    /// Clicking anywhere on this view (its empty parts too) calls `open`; the pointer becomes a hand over it, and
    /// `help` shows as its tooltip.
    func opensPlayer(_ open: @escaping () -> Void, help: String) -> some View {
        contentShape(Rectangle())
            .onTapGesture(perform: open)
            .pointerStyle(.link)
            .help(help)
    }
}
