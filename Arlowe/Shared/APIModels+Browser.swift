import Foundation

/// The browser extension's part of the API's JSON shapes (phase 13.2.2): what the native messaging host sends, and the
/// tab sessions `/v1/state` shows as `browserSessions`. The routes that use them are in App/Server/BrowserRoutes.swift.
///
/// In Shared/ because `API.State` (APIModels.swift) holds `[BrowserSession]`: every client of the state needs them.
extension API {
    /// Body of `PUT /v1/browsers/{id}/sessions`.
    struct PutBrowserSessions: Codable, Equatable, Sendable {
        let sessions: [PutBrowserSession]
    }

    /// One tab's session as the extension sends it. Only `tabId`, `title` and `state` are required.
    struct PutBrowserSession: Codable, Equatable, Sendable {
        let tabId: Int
        let title: String
        let artist: String?
        let album: String?
        let artwork: [Artwork]?
        /// "playing" | "paused"
        let state: String
        /// Seconds into the media at `readAt`.
        let position: Double?
        /// Seconds; absent when unknown or live.
        let duration: Double?
        /// When `position` was read: milliseconds since 1970 (JavaScript's `Date.now()`).
        let readAt: Double?
        let isLive: Bool?
        let muted: Bool?
        let canPrevious: Bool?
        let canNext: Bool?
        let canSeek: Bool?
        let url: String?
    }

    struct Artwork: Codable, Equatable, Sendable {
        let src: String
        /// The page's size hint, e.g. "300x300".
        let sizes: String?
    }

    /// One tab's session in `/v1/state` (`browserSessions`).
    struct BrowserSession: Codable, Equatable, Sendable {
        /// The connection it came over (one per browser host process).
        let browserId: String
        /// The browser app, e.g. "com.google.Chrome"; absent when the host couldn't tell.
        let browserBundleId: String?
        let browserName: String?
        let tabId: Int
        let title: String
        let artist: String
        let album: String
        let artwork: [Artwork]
        /// "playing" | "paused"
        let state: String
        let position: Double?
        let duration: Double?
        /// When `position` was read, milliseconds since 1970. While playing, the position now is
        /// `position + (Date.now() - readAt) / 1000`.
        let readAt: Double?
        let isLive: Bool
        let muted: Bool
        let canPrevious: Bool
        let canNext: Bool
        let canSeek: Bool
        let url: String?
    }

    /// Body of `POST /v1/browsers/{id}/commands`.
    struct PostBrowserCommand: Codable, Equatable, Sendable {
        let tabId: Int
        /// "playPause" | "previous" | "next" | "seek" | "focus"
        let command: String
        /// Seconds, for "seek".
        let position: Double?
    }
}
