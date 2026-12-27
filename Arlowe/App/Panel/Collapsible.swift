import SwiftUI

/// What the panel's collapsible sections share: the animation, the content's slide, and remembering which are
/// collapsed. Currently Playing, each browser's section, Output Devices, Input Devices and Routed Apps all use it.
///
/// **Remembering.** Each section keeps its state in a plain `@State`, read with `isCollapsed(_:)` when the view is
/// created and written back with `save(_:_:)` on every change. Not `@AppStorage`: its changes reach the view through
/// UserDefaults, outside the `withAnimation` around them, so nothing would animate.
enum Collapsible {
    /// Collapsing and expanding: the content's slide and fade, the chevron's turn, the badge.
    static let animation = Animation.easeInOut(duration: 0.2)

    /// The UserDefaults keys, one per section. A struct rather than an enum: the browser sections come and go, one
    /// key per browser app.
    struct Key: Equatable, Sendable {
        let rawValue: String

        static let nowPlaying = Key(rawValue: "nowPlayingCollapsed")
        static let outputDevices = Key(rawValue: "outputDevicesCollapsed")
        static let inputDevices = Key(rawValue: "inputDevicesCollapsed")
        static let routedApps = Key(rawValue: "routedAppsCollapsed")
        static let mcpServer = Key(rawValue: "mcpServerCollapsed")
        static let commandLineTool = Key(rawValue: "commandLineToolCollapsed")
        static let volumeOverlay = Key(rawValue: "volumeOverlayCollapsed")
        static let systemPlayers = Key(rawValue: "systemPlayersCollapsed")

        /// A browser's section (13.5), by `BrowserPanel.Group.id`, its bundle ID:
        /// "browserCollapsed.com.google.Chrome". Kept when the browser quits, so the section comes back as it was.
        static func browser(_ groupID: String) -> Key { Key(rawValue: "browserCollapsed.\(groupID)") }
    }

    static func isCollapsed(_ key: Key) -> Bool {
        UserDefaults.standard.bool(forKey: key.rawValue)
    }

    /// Like `isCollapsed(_:)` but returns `default` when the key has never been written. Use for sections that
    /// should start collapsed (MCP Server): a plain `bool(forKey:)` would read `false` and show them expanded.
    static func isCollapsed(_ key: Key, default fallback: Bool) -> Bool {
        if UserDefaults.standard.object(forKey: key.rawValue) == nil { return fallback }
        return UserDefaults.standard.bool(forKey: key.rawValue)
    }

    static func save(_ isCollapsed: Bool, _ key: Key) {
        UserDefaults.standard.set(isCollapsed, forKey: key.rawValue)
    }
}

/// A section's content, which slides up under its heading while fading out when collapsed (and back down and in
/// when expanded). Clipped, so it disappears at the heading's bottom edge instead of sliding over it, and its height
/// shrinks along with the slide, pulling up what's below.
///
/// `spacing` is both the gap between the content's items and the gap above the first one, the heading's gap. It's
/// padding inside the container rather than spacing in the section's stack: collapsed, the container is empty, and
/// a stack would still put a gap before it.
struct CollapsibleContent<Content: View>: View {
    let isCollapsed: Bool
    var spacing: CGFloat = 8
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            if !isCollapsed {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .padding(.top, spacing)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .clipped()
    }
}

/// A section title that hides and shows its section: the title, a chevron (down when open, right when collapsed)
/// and, while collapsed, a badge counting what's hidden. Only these are the button: buttons to the right of the title
/// (⌨, ⊕) stay their own.
struct CollapsibleTitle: View {
    let title: String
    /// How many items the section holds, for the badge. No badge when 0.
    let count: Int
    @Binding var isCollapsed: Bool

    var body: some View {
        Button {
            withAnimation(Collapsible.animation) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                SectionTitle(title)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                if isCollapsed, count > 0 {
                    Badge("\(count)")
                }
            }
            .contentShape(Rectangle())  // the gaps between title, chevron and badge are clickable too
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show \(title)" : "Hide \(title)")
        .accessibilityLabel(title)
        .accessibilityValue(isCollapsed ? "collapsed, \(count)" : "expanded")
    }
}
