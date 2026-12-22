import SwiftUI

/// One browser's section in the panel (13.5): "Google Chrome" with a player per tab that is playing or paused, just
/// below Currently Playing and looking like it. One section per browser app (`BrowserPanel.groups`). There's only a
/// section while the browser has such tabs: without the extension, or with nothing playing, there's none, and no
/// notice either.
///
/// Each section collapses on its own, remembered per browser (`Collapsible.Key.browser`), so the tabs can be put
/// away while Spotify stays open, or the other way round.
///
/// Everything comes pushed from the extension (`BrowserSessions`): no polling. The progress bar moves on by itself
/// between updates, as for Spotify.
struct BrowserSection: View {
    let group: BrowserPanel.Group
    let model: AppModel

    @State private var isCollapsed: Bool
    /// Each tab's text column height, by `BrowserPanel.Tab.id`; see `NowPlayingSection.coverSize`.
    @State private var columnHeights: [String: CGFloat] = [:]

    /// The cover is about 64 pt, so at 2× a 128 px image is enough: no need to download YouTube's 1280 px one.
    private static let artworkPixels = 128

    init(group: BrowserPanel.Group, model: AppModel) {
        self.group = group
        self.model = model
        _isCollapsed = State(initialValue: Collapsible.isCollapsed(.browser(group.id)))
    }

    private var coverSize: CGFloat {
        group.tabs.compactMap { columnHeights[$0.id] }.max() ?? 64
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlayersHeading(title: group.name, count: group.tabs.count, isCollapsed: $isCollapsed)
            CollapsibleContent(isCollapsed: isCollapsed) {
                players
            }
        }
        .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .browser(group.id)) }
    }

    private var players: some View {
        VStack(spacing: 0) {
            ForEach(Array(group.tabs.enumerated()), id: \.element.id) { index, tab in
                if index > 0 {
                    Divider()
                }
                row(tab).padding(10)
            }
        }
        .playersBox()
    }

    private func row(_ tab: BrowserPanel.Tab) -> some View {
        let artworkURL = BrowserPanel.bestArtwork(tab.session.artwork, pixels: Self.artworkPixels)
        return NowPlayingRow(session: MediaSession(browserTab: tab, artworkURL: artworkURL),
                             artwork: artworkURL.flatMap { model.browserArtwork.images[$0] },
                             openLabel: "show this tab in \(group.name)", coverSize: coverSize,
                             onColumnHeight: { columnHeights[tab.id] = $0 },
                             onOpen: { model.focusTab(tab) },
                             onCommand: { model.sendToTab($0, tab) },
                             onSeek: { model.seekTab(tab, to: $0) },
                             canPrevious: tab.session.canPrevious, canNext: tab.session.canNext,
                             canSeek: tab.session.canSeek, isMuted: tab.session.muted)
            // Once per image: a new video's artwork is fetched as its row shows it, and the cache keeps it.
            .task(id: artworkURL) {
                if let artworkURL { await model.browserArtwork.load(artworkURL) }
            }
    }
}
