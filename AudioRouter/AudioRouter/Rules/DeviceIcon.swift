/// The icons a user can pick for an output device in the menu bar panel, instead of the one its transport gives it
/// (USB → hi-fi speaker, Bluetooth → headphones, …): a USB DAC driving headphones, Bluetooth earbuds, a HomePod over
/// AirPlay. The raw values are what settings.json stores.
enum DeviceIcon: String, CaseIterable, Sendable {
    case speaker
    case hifiSpeaker
    case stereoSpeakers
    case homePod
    case headphones
    case earbuds
    case airPods
    case laptop
    case display
    case tv
    case airPlay

    /// The SF Symbol shown in the panel.
    var symbol: String {
        switch self {
        case .speaker: "speaker.wave.2"
        case .hifiSpeaker: "hifispeaker"
        case .stereoSpeakers: "hifispeaker.2"
        case .homePod: "homepod"
        case .headphones: "headphones"
        case .earbuds: "earbuds"
        case .airPods: "airpods"
        case .laptop: "laptopcomputer"
        case .display: "display"
        case .tv: "tv"
        case .airPlay: "airplayaudio"
        }
    }

    /// Its name in the icon menu.
    var title: String {
        switch self {
        case .speaker: "Speaker"
        case .hifiSpeaker: "Hi-Fi Speaker"
        case .stereoSpeakers: "Stereo Speakers"
        case .homePod: "HomePod"
        case .headphones: "Headphones"
        case .earbuds: "Earbuds"
        case .airPods: "AirPods"
        case .laptop: "Laptop"
        case .display: "Display"
        case .tv: "TV"
        case .airPlay: "AirPlay"
        }
    }
}

/// A device's chosen icon, saved in settings.json as the top-level `deviceIcons` list; absent (or empty) means every
/// device shows its automatic icon.
///
/// ```json
/// "deviceIcons" : [ { "deviceName" : "Schiit Modi", "deviceUID" : "AppleUSBAudioEngine:…", "icon" : "headphones" } ]
/// ```
///
/// `icon` stays a plain string, not a `DeviceIcon`: a value this version doesn't know (a typo, or a newer version's
/// icon) then can't make the whole file unreadable. It shows as the automatic icon, and stays in the file untouched.
struct CustomDeviceIcon: Codable, Hashable, Sendable {
    /// The device's UID: what identifies it across replugs and reboots.
    let deviceUID: String
    /// Remembered so the file says which device this is, also while it's unplugged.
    var deviceName: String?
    /// A `DeviceIcon` raw value.
    var icon: String
}
