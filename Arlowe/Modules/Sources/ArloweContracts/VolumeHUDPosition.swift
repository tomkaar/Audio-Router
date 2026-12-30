/// Where the volume overlay shows: along the top of the screen with the mouse, under the menu bar.
/// The raw values are what settings.json and the API use.
///
/// In ArloweContracts because the API's settings (`API.Settings`, APIModels.swift) carry it; the app's own `Settings`
/// (App/Rules/Settings.swift) and the overlay (App/HUD/VolumeHUD.swift) use the same type.
public enum VolumeHUDPosition: String, Codable, CaseIterable, Sendable {
    case topLeft
    case topMiddle
    case topRight
}
