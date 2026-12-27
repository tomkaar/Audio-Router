import AppKit
import Foundation
import Observation

/// What the menu bar panel shows of the browsers' tabs (13.4): one section per browser app, and each tab as a player
/// like Currently Playing's. Pure functions over `BrowserSessions`' values, plus the artwork cache.
enum BrowserPanel {
    /// One tab, with the browser connection it came over (commands go back over that one).
    struct Tab: Identifiable, Equatable, Sendable {
        let browserID: String
        let bundleID: String?
        let session: BrowserTabSession

        var id: String { "\(browserID)#\(session.tabID)" }
    }

    /// One browser app's section: "Google Chrome" with its tabs.
    struct Group: Identifiable, Equatable, Sendable {
        /// The browser's bundle ID, else its name, else the connection: what the section's collapsed state is
        /// remembered by.
        let id: String
        let name: String
        let bundleID: String?
        let tabs: [Tab]
    }

    /// One group per browser app, by bundle ID (two Chrome profiles are two connections of one app, one section).
    /// Groups without tabs are left out: a browser without the extension, or with nothing playing, has no section.
    /// Sections sorted by name, tabs by tab ID, so nothing jumps around as tabs play and pause.
    static func groups(from browsers: [BrowserSessions.Browser]) -> [Group] {
        var byKey: [String: (name: String, bundleID: String?, tabs: [Tab])] = [:]
        for browser in browsers where !browser.sessions.isEmpty {
            let key = browser.bundleID ?? browser.name ?? browser.id
            var group = byKey[key] ?? (browser.name ?? browser.bundleID ?? "Browser", browser.bundleID, [])
            group.tabs += browser.sessions.map { Tab(browserID: browser.id, bundleID: browser.bundleID, session: $0) }
            byKey[key] = group
        }
        return byKey
            .map { key, group in
                Group(id: key, name: group.name, bundleID: group.bundleID,
                      tabs: group.tabs.sorted { ($0.session.tabID, $0.browserID) < ($1.session.tabID, $1.browserID) })
            }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// The image to show for a tab of `pixels` × `pixels` (the cover at the screen's scale): the smallest https one at
    /// least that big, else the biggest. Images without a size hint come after the sized ones. nil without https art.
    static func bestArtwork(_ artwork: [BrowserTabSession.Artwork], pixels: Int) -> URL? {
        let candidates = artwork.compactMap { art -> (url: URL, size: Int?)? in
            // Only https: the address comes from a web page, so don't fetch just anything.
            guard let url = URL(string: art.src), url.scheme == "https" else { return nil }
            return (url, art.sizes.flatMap(largestSide))
        }
        let sized = candidates.filter { $0.size != nil }
        if let fits = sized.filter({ $0.size! >= pixels }).min(by: { $0.size! < $1.size! }) { return fits.url }
        if let biggest = sized.max(by: { $0.size! < $1.size! }) { return biggest.url }
        return candidates.first?.url
    }

    /// "300x300" → 300; "96x96 128x128" (several sizes in one hint) → 128; "any" or junk → nil.
    static func largestSide(_ sizes: String) -> Int? {
        sizes.split(separator: " ")
            .compactMap { size -> Int? in
                let sides = size.lowercased().split(separator: "x").compactMap { Int($0) }
                return sides.count == 2 ? min(sides[0], sides[1]) : nil
            }
            .max()
    }
}

extension MediaSession {
    /// A tab as a player, for the panel's player row. The bundle ID is the browser's: the row puts its icon on the
    /// cover's corner. The track ID changes with the title, so the progress bar and artwork treat a new video as a
    /// new track.
    init(browserTab tab: BrowserPanel.Tab, artworkURL: URL?) {
        let session = tab.session
        self.init(bundleID: tab.bundleID ?? "", trackID: "\(tab.id)|\(session.title)", title: session.title,
                  artist: session.artist, album: session.album,
                  state: session.state == .playing ? .playing : .paused,
                  position: session.position, duration: session.isLive ? nil : session.duration,
                  artworkURL: artworkURL, positionDate: session.positionDate)
    }
}

/// The tabs' artwork, downloaded once per address and kept for the most recent `capacity` addresses. The panel asks
/// for a tab's image when its row appears (`load`), and shows it from `images` once there.
@MainActor
@Observable
final class BrowserArtwork {
    /// Decoded-pixel cap: a page can set a tiny file that decodes to a huge bitmap. 4096×4096 is well above
    /// any Retina cover we show and still bounds the RAM an accepted image can occupy at ~67 MB.
    nonisolated static let maxPixels = 4096 * 4096

    private(set) var images: [URL: NSImage] = [:]
    @ObservationIgnored private var order: [URL] = []
    @ObservationIgnored private var loading: Set<URL> = []
    @ObservationIgnored private let capacity: Int
    @ObservationIgnored private let fetch: @Sendable (URL) async -> Data?

    init(capacity: Int = 40, fetch: @escaping @Sendable (URL) async -> Data? = SafeImageFetcher.fetchImage) {
        self.capacity = capacity
        self.fetch = fetch
    }

    /// Downloads `url`'s image unless it's already here or on its way. Images that decode to more than
    /// `maxPixels` are dropped.
    func load(_ url: URL) async {
        guard images[url] == nil, !loading.contains(url) else { return }
        loading.insert(url)
        defer { loading.remove(url) }
        guard let data = await fetch(url), let image = NSImage(data: data) else { return }
        guard Self.isWithinPixelBudget(image) else { return }
        images[url] = image
        order.append(url)
        while order.count > capacity { images[order.removeFirst()] = nil }
    }

    /// True iff every representation in `image` fits within `maxPixels` and reports positive dimensions.
    /// Overflow-safe: a `pixelsWide * pixelsHigh` that wraps `Int` is treated as over-budget.
    nonisolated static func isWithinPixelBudget(_ image: NSImage) -> Bool {
        guard !image.representations.isEmpty else { return false }
        for rep in image.representations {
            if !isWithinPixelBudget(width: rep.pixelsWide, height: rep.pixelsHigh) { return false }
        }
        return true
    }

    nonisolated static func isWithinPixelBudget(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let (product, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && product <= maxPixels
    }
}
