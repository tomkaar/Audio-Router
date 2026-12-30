import ArloweCore
import Observation

/// What only the panel and the menu bar icon need, on top of the shared `AppModel`: the players in Currently Playing,
/// the update check, the login item, the command line tool, and whether the API is up. The API, the CLI and Raycast
/// know nothing of these.
///
/// Anything another way in could also do (route an app, set a volume, hide a device) belongs in `AppModel`, so it has
/// the same result from everywhere. The views call `app` for that.
///
/// Arlowe's mood is in PanelModel+Mood, the other apps' players in PanelModel+SystemPlayers.
@MainActor
@Observable
final class PanelModel {
    /// The shared model: devices, rules, volumes.
    let app: AppModel
    /// What Spotify and Music are playing, for the panel's "Currently Playing" section. The panel starts and stops its
    /// polling.
    let media: MediaSessionManager
    /// What every other app plays, if the user turned that on; see PanelModel+SystemPlayers. The panel starts and
    /// stops it, like `media`.
    let systemPlayers: SystemPlayers
    /// Whether a newer Arlowe Audio Router is on GitHub, for the panel's notice. Started by the app (not under tests).
    let updates: UpdateChecker
    /// The login item toggle.
    let launchAtLogin = LaunchAtLogin()
    /// The `arlowe` link in /usr/local/bin.
    let commandLineTool = CommandLineTool()
    /// Whether the API is up, as reported by `APIServer`. A value, not text, so Arlowe's mood can tell starting from
    /// failed (see PanelModel+Mood).
    var apiState: APIState = .notStarted

    init(
        app: AppModel,
        media: MediaSessionManager = MediaSessionManager(),
        systemPlayers: SystemPlayers = SystemPlayers(),
        updates: UpdateChecker = UpdateChecker()
    ) {
        self.app = app
        self.media = media
        self.systemPlayers = systemPlayers
        self.updates = updates
    }

    /// Stops everything that runs in the background. Called at quit (via `Shutdown`).
    func stop() {
        media.stopPolling()
        systemPlayers.stop()
        updates.stop()
    }
}
