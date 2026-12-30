/// The JSON shapes of the socket API: the contract with the Raycast extension (described in web/openapi.yaml).
///
/// Deliberately separate from the app's own types (`AudioDevice`, `Rule`, `RuleStatus`…). Renaming a Swift property
/// must never silently rename a JSON field Raycast depends on. Here every field name *is* the contract, and the
/// mapping from app types happens in one place (APIRoutes). Codable both ways, so tests can decode responses the way
/// the client will.
///
/// Optional fields are left out of the JSON when nil (Swift's synthesized `encodeIfPresent`), so TypeScript sees them
/// as optional properties.
public enum API {
    public struct State: Codable, Equatable, Sendable {
        public let version: String
        /// "granted" | "denied" | "notDetermined" | "unknown"
        public let permission: String
        public let devices: [Device]
        /// Apps with audio processes right now (playing or not), sorted by name.
        public let apps: [App]
        /// Sorted by app name.
        public let rules: [Rule]
        /// The default output's own volume and mute. Absent if there's no default output.
        public let systemVolume: SystemVolume?
        /// The device the volume keys control instead of the default output. Absent when not set (the keys do what
        /// macOS does).
        public let activeAudioDevice: ActiveAudioDevice?
        /// Devices left out of the device pickers, connected or not, in the order they were hidden. Always present
        /// (empty when nothing is hidden).
        public let hiddenDevices: [HiddenDevice]
        /// The user's preferences for the helper, saved in settings.json.
        public let settings: Settings
        /// Connected input devices (microphones), sorted by `name` (phase 12). The same shape as `devices`, for the
        /// input side: `isDefault` is the default input, `volume`/`muted` its gain and mute, `isHidden` hidden as an
        /// input. A device with a mic and a speaker (EarPods) is in both lists, under one UID and one name.
        public let inputDevices: [Device]
        /// Inputs left out of the input lists, connected or not, in the order they were hidden. Separate from
        /// `hiddenDevices`. Always present (empty when none is).
        public let hiddenInputs: [HiddenDevice]

        public init(version: String, permission: String, devices: [Device], apps: [App], rules: [Rule],
                    systemVolume: SystemVolume?, activeAudioDevice: ActiveAudioDevice?, hiddenDevices: [HiddenDevice],
                    settings: Settings, inputDevices: [Device], hiddenInputs: [HiddenDevice]) {
            self.version = version
            self.permission = permission
            self.devices = devices
            self.apps = apps
            self.rules = rules
            self.systemVolume = systemVolume
            self.activeAudioDevice = activeAudioDevice
            self.hiddenDevices = hiddenDevices
            self.settings = settings
            self.inputDevices = inputDevices
            self.hiddenInputs = hiddenInputs
        }
    }

    /// Also the body of `PUT /v1/settings`, where every field is optional (what's left out keeps its value).
    public struct Settings: Codable, Equatable, Sendable {
        /// Show Arlowe Audio Router's own volume overlay for the volume keys it takes.
        public let showVolumeHUD: Bool
        /// Where that overlay shows: `topLeft`, `topMiddle` or `topRight` (the default).
        public let volumeHUDPosition: VolumeHUDPosition
        /// MCP server opt-in flags (Phase 16). Always written; all four default false.
        public let mcp: MCPSettings

        public init(showVolumeHUD: Bool, volumeHUDPosition: VolumeHUDPosition, mcp: MCPSettings = MCPSettings()) {
            self.showVolumeHUD = showVolumeHUD
            self.volumeHUDPosition = volumeHUDPosition
            self.mcp = mcp
        }
    }

    /// Body of `PUT /v1/devices/{deviceUID}/name`. Blank = macOS's name again (as `DELETE`).
    public struct PutDeviceName: Codable, Equatable, Sendable {
        public let name: String

        public init(name: String) {
            self.name = name
        }
    }

    public struct PutSettings: Codable, Equatable, Sendable {
        public let showVolumeHUD: Bool?
        /// A value other than the three positions fails decoding: `invalid_body`.
        public let volumeHUDPosition: VolumeHUDPosition?
        /// Partial MCP flag update: each sub-field left out keeps its value. The whole `mcp` object left out keeps
        /// all four.
        public let mcp: PutMCPSettings?

        public init(showVolumeHUD: Bool? = nil,
             volumeHUDPosition: VolumeHUDPosition? = nil,
             mcp: PutMCPSettings? = nil) {
            self.showVolumeHUD = showVolumeHUD
            self.volumeHUDPosition = volumeHUDPosition
            self.mcp = mcp
        }
    }

    /// Partial update of `settings.mcp`: each field left out keeps its value. Separate from `MCPSettings` because
    /// that one has concrete `Bool` fields (always present in the state); this one's are all optional.
    public struct PutMCPSettings: Codable, Equatable, Sendable {
        public let enabled: Bool?
        public let observe: Bool?
        public let adjust: Bool?
        public let route: Bool?

        public init(enabled: Bool? = nil, observe: Bool? = nil, adjust: Bool? = nil, route: Bool? = nil) {
            self.enabled = enabled
            self.observe = observe
            self.adjust = adjust
            self.route = route
        }
    }

    /// A device hidden from the pickers. Hidden only from lists: rules routed to it, the system volume and the volume
    /// keys keep working on it.
    public struct HiddenDevice: Codable, Equatable, Sendable {
        public let deviceUID: String
        /// The name to show (the user's, else macOS's), or the remembered one while it's unplugged. Absent if none
        /// is known.
        public let deviceName: String?
        public let isConnected: Bool

        public init(deviceUID: String, deviceName: String?, isConnected: Bool) {
            self.deviceUID = deviceUID
            self.deviceName = deviceName
            self.isConnected = isConnected
        }
    }

    public struct ActiveAudioDevice: Codable, Equatable, Sendable {
        public let deviceUID: String
        /// The name to show (the user's, else macOS's), or the remembered one while it's unplugged. Absent if none
        /// is known (a hand-written settings.json without a name, device unplugged).
        public let deviceName: String?
        /// False while it's unplugged: the volume keys then go to macOS as usual.
        public let isConnected: Bool
        /// The device's own volume, 0…1, as the volume keys change it. Absent while unplugged, or if the device has
        /// no volume control (the up/down keys then go to macOS).
        public let volume: Double?
        /// Absent while unplugged, or if the device can't mute (the mute key then goes to macOS).
        public let muted: Bool?
        /// "active" | "needs-accessibility" | "tap-failed": whether Arlowe Audio Router has the volume keys. ("off" never
        /// appears here: that's when there's no active device.)
        public let volumeKeys: String

        public init(deviceUID: String, deviceName: String?, isConnected: Bool, volume: Double?, muted: Bool?,
                    volumeKeys: String) {
            self.deviceUID = deviceUID
            self.deviceName = deviceName
            self.isConnected = isConnected
            self.volume = volume
            self.muted = muted
            self.volumeKeys = volumeKeys
        }
    }

    /// Body of `PUT /v1/active-device`.
    public struct PutActiveAudioDevice: Codable, Equatable, Sendable {
        public let deviceUID: String

        public init(deviceUID: String) {
            self.deviceUID = deviceUID
        }
    }

    /// Body of `PUT /v1/default-output`.
    public struct PutDefaultOutput: Codable, Equatable, Sendable {
        public let deviceUID: String

        public init(deviceUID: String) {
            self.deviceUID = deviceUID
        }
    }

    /// Body of `PUT /v1/default-input`.
    public struct PutDefaultInput: Codable, Equatable, Sendable {
        public let deviceUID: String

        public init(deviceUID: String) {
            self.deviceUID = deviceUID
        }
    }

    public struct SystemVolume: Codable, Equatable, Sendable {
        /// The default output device it belongs to.
        public let deviceUID: String
        public let deviceName: String
        /// 0…1 as the system slider shows it. Absent if the device has no volume control.
        public let volume: Double?
        /// Absent if the device can't mute.
        public let muted: Bool?

        public init(deviceUID: String, deviceName: String, volume: Double?, muted: Bool?) {
            self.deviceUID = deviceUID
            self.deviceName = deviceName
            self.volume = volume
            self.muted = muted
        }
    }

    /// Body of `PUT /v1/system-volume` and `PUT /v1/devices/{deviceUID}/volume`. All optional.
    public struct PutOutputVolume: Codable, Equatable, Sendable {
        public let volume: Double?
        public let muted: Bool?
        /// True: also unmute the device if it's muted, for a volume that should be heard. Unlike `muted: false`, a
        /// device that can't mute doesn't refuse it. Left out: a volume leaves the mute alone. `muted` wins if given.
        public let unmute: Bool?

        public init(volume: Double? = nil, muted: Bool? = nil, unmute: Bool? = nil) {
            self.volume = volume
            self.muted = muted
            self.unmute = unmute
        }
    }

    /// Body of `PUT /v1/input-devices/{deviceUID}/volume`. Both optional and independent: a new gain never unmutes a mic.
    public struct PutVolume: Codable, Equatable, Sendable {
        public let volume: Double?
        public let muted: Bool?

        public init(volume: Double?, muted: Bool?) {
            self.volume = volume
            self.muted = muted
        }
    }

    public struct Device: Codable, Equatable, Sendable {
        public let uid: String
        /// The name to show: the one the user gave it in Arlowe Audio Router, else macOS's.
        public let name: String
        /// macOS's name for it, from its driver (the same as `name` unless it was renamed).
        public let systemName: String
        /// "built-in" | "usb" | "bluetooth" | "bluetooth-le" | "hdmi" | "displayport" | "airplay" | "thunderbolt" |
        /// "virtual" | "aggregate" | "other"
        public let transport: String
        public let isDefault: Bool
        /// The device's own volume, 0…1 (what the volume keys or Control Center change for it). Absent if it has no
        /// volume control (often HDMI/DisplayPort), or for a moment after it's plugged in.
        public let volume: Double?
        /// The device's own mute. Absent if it can't mute.
        public let muted: Bool?
        /// Hidden from the device pickers (also listed in `hiddenDevices`). Still a device: clients leave it out of
        /// lists to pick from, not out of what already uses it.
        public let isHidden: Bool

        public init(uid: String, name: String, systemName: String, transport: String, isDefault: Bool,
                    volume: Double?, muted: Bool?, isHidden: Bool) {
            self.uid = uid
            self.name = name
            self.systemName = systemName
            self.transport = transport
            self.isDefault = isDefault
            self.volume = volume
            self.muted = muted
            self.isHidden = isHidden
        }
    }

    public struct App: Codable, Equatable, Sendable {
        public let bundleId: String
        public let name: String
        public let isPlaying: Bool

        public init(bundleId: String, name: String, isPlaying: Bool) {
            self.bundleId = bundleId
            self.name = name
            self.isPlaying = isPlaying
        }
    }

    /// One app's rule. The flat device/volume/mute fields describe its **main** destination (the first of
    /// `destinations`), as they did before a rule could have several: clients that only know one device keep working.
    public struct Rule: Codable, Equatable, Sendable {
        public let bundleId: String
        public let appName: String?
        /// The main destination's fixed device. Absent when it follows the system default.
        public let deviceUID: String?
        /// True: the rule follows the system default output, whichever device that is.
        public let followsSystemDefault: Bool
        /// Name of the device the rule routes to (for a default-following rule: the current default). While a fixed
        /// device is unplugged, the name settings.json remembers; absent if none is known (or there's no default).
        public let deviceName: String?
        /// 0…1, the rule's volume (1 = unchanged). Perceptual: 0.5 sounds about half as loud. Kept while muted.
        public let volume: Double
        /// Silenced. Independent of `volume`: unmuting brings the same level back.
        public let muted: Bool
        /// The rule as a whole: "active" | "waiting-for-app" | "device-missing" | "no-permission" | "error" | "pending".
        /// With several destinations: the first error if any, else active/waiting while at least one plays;
        /// "device-missing" only when none can (the app then plays untapped on the default output).
        public let status: String
        /// Only with status "error".
        public let error: String?
        /// Every device the app plays on, main first. Always at least one.
        public let destinations: [Destination]

        public init(bundleId: String, appName: String?, deviceUID: String?, followsSystemDefault: Bool,
                    deviceName: String?, volume: Double, muted: Bool, status: String, error: String?,
                    destinations: [Destination]) {
            self.bundleId = bundleId
            self.appName = appName
            self.deviceUID = deviceUID
            self.followsSystemDefault = followsSystemDefault
            self.deviceName = deviceName
            self.volume = volume
            self.muted = muted
            self.status = status
            self.error = error
            self.destinations = destinations
        }
    }

    /// One device a rule plays its app on, with its own level and status.
    public struct Destination: Codable, Equatable, Sendable {
        /// The fixed device. Absent when it follows the system default.
        public let deviceUID: String?
        public let followsSystemDefault: Bool
        /// Name of the device it plays on, as for the rule: remembered while unplugged, absent if none is known.
        public let deviceName: String?
        /// 0…1, perceptual, kept while muted.
        public let volume: Double
        public let muted: Bool
        /// "active" | "waiting-for-app" | "device-missing" | "same-device" | "no-permission" | "error" | "pending".
        /// "same-device": it resolves to a device an earlier destination already plays the app on (the default, and
        /// that device by name), so it doesn't play it a second time.
        public let status: String
        /// Only with status "error".
        public let error: String?

        public init(deviceUID: String?, followsSystemDefault: Bool, deviceName: String?, volume: Double, muted: Bool,
                    status: String, error: String?) {
            self.deviceUID = deviceUID
            self.followsSystemDefault = followsSystemDefault
            self.deviceName = deviceName
            self.volume = volume
            self.muted = muted
            self.status = status
            self.error = error
        }
    }

    /// Body of `PUT /v1/rules/{bundleId}/destinations/{device}`. Both optional (an empty body is fine): what's left
    /// out keeps its current value, or for a new destination starts at full volume, unmuted.
    public struct PutDestination: Codable, Equatable, Sendable {
        public let volume: Double?
        public let muted: Bool?

        public init(volume: Double?, muted: Bool?) {
            self.volume = volume
            self.muted = muted
        }
    }

    /// Body of `PUT /v1/rules/{bundleId}/output`: where the app plays. An app without a rule gets one.
    public struct PutAppOutput: Codable, Equatable, Sendable {
        /// A connected output's UID, or `default` to follow the system default.
        public let device: String
        /// True: also there, the other devices stay. Left out or false: only there.
        public let add: Bool?
        /// The name to remember for when the app isn't running. Left out: the running app's. A rule that has one keeps it.
        public let appName: String?

        public init(device: String, add: Bool?, appName: String? = nil) {
            self.device = device
            self.add = add
            self.appName = appName
        }
    }

    /// Body of `PUT /v1/rules/{bundleId}/volume`. Also unmutes the app where the volume is set.
    public struct PutAppVolume: Codable, Equatable, Sendable {
        /// 0…1.
        public let volume: Double
        /// One of the devices the app plays on: its UID, or `default` for the system default. An app on several
        /// devices needs this or `allDevices` (`several_devices` otherwise).
        public let device: String?
        /// Every device the app plays on. Not with `device`.
        public let allDevices: Bool?
        /// An app without a rule: true makes one that follows the system default, so there's a volume to set.
        /// Left out or false: `rule_not_found`.
        public let createRule: Bool?
        /// The new rule's name, remembered for when the app isn't running. Left out: the running app's.
        public let appName: String?

        public init(volume: Double, device: String?, allDevices: Bool?, createRule: Bool?, appName: String? = nil) {
            self.volume = volume
            self.device = device
            self.allDevices = allDevices
            self.createRule = createRule
            self.appName = appName
        }
    }

    /// Body of `PUT /v1/rules/{bundleId}/mute`: the app on every device it plays on.
    public struct PutAppMute: Codable, Equatable, Sendable {
        public let muted: Bool
        /// An app without a rule: true makes one that follows the system default, so there's something to mute.
        /// Left out or false: `rule_not_found`.
        public let createRule: Bool?
        /// The new rule's name, remembered for when the app isn't running. Left out: the running app's.
        public let appName: String?

        public init(muted: Bool, createRule: Bool?, appName: String? = nil) {
            self.muted = muted
            self.createRule = createRule
            self.appName = appName
        }
    }

    /// Body of `PUT /v1/rules/{bundleId}`. Every field is optional: what's left out keeps its current value. A new
    /// rule needs an output: `deviceUID` or `followsSystemDefault: true` (not both).
    public struct PutRule: Codable, Equatable, Sendable {
        public let deviceUID: String?
        public let followsSystemDefault: Bool?
        /// Display name, remembered for when the app isn't running. Falls back to the running app's name.
        public let appName: String?
        /// 0…1. Out of range is an error (not clamped): it's a client bug, better reported than guessed.
        public let volume: Double?
        /// Independent of `volume`: setting one never changes the other.
        public let muted: Bool?

        public init(deviceUID: String?, followsSystemDefault: Bool?, appName: String?, volume: Double?,
                    muted: Bool?) {
            self.deviceUID = deviceUID
            self.followsSystemDefault = followsSystemDefault
            self.appName = appName
            self.volume = volume
            self.muted = muted
        }
    }
}
