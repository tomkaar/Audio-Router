import Foundation

/// One line of the bridge's output: a JSON object with one of the two keys.
struct Message: Encodable {
    /// Every player, each time any of them changes. The first line is always this, even when there are none.
    var players: [Player]?
    /// One player's cover, only when it changes: it's far bigger than the rest, so it isn't repeated on play/pause.
    var artwork: Artwork?
}

struct Player: Encodable, Equatable {
    /// Tells players apart: two apps can share a bundle ID (Safari and other WebKit browsers play through the same
    /// helper).
    let pid: Int32
    let bundleID: String?
    /// The app a helper process plays for, e.g. Safari for its WebKit helper.
    let parentBundleID: String?
    /// Changes with the track. Made from the names, since not every app gives its tracks an ID.
    var trackID = ""
    var title = ""
    var artist = ""
    var album = ""
    var isPlaying = false
    /// Seconds into the track at `positionDate`.
    var position: Double?
    /// Seconds since 1970.
    var positionDate: Double?
    /// The track's length in seconds; nil when unknown or live.
    var duration: Double?
    var canPrevious = false
    var canNext = false
    var canSeek = false
    /// How many seconds the app's own skip buttons go (Podcasts: 15 back, 30 forward); nil if it has none.
    var skipBackward: Double?
    var skipForward: Double?
}

struct Artwork: Encodable, Equatable {
    let pid: Int32
    /// The `Player.trackID` it belongs to.
    let trackID: String
    /// PNG or JPEG; base64 in the JSON.
    let data: Data
}

/// One line of the bridge's input: `{"pid":123,"command":"next"}`, `{"pid":123,"command":"seek","position":60}`,
/// `{"pid":123,"command":"skip","seconds":-15}`.
struct Command: Decodable {
    enum Name: String, Decodable {
        case previous, playPause, next, seek, skip
    }

    /// The `Player.pid` it's for.
    let pid: Int32
    let command: Name
    /// Seconds into the track; only for `seek`.
    let position: Double?
    /// How far, negative for back; only for `skip`.
    let seconds: Double?
}
