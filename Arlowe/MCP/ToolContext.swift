import ArloweContracts
import Foundation

/// A snapshot of the `mcp` settings the server was started with (Phase 16.6). The MCP server reads
/// `~/Library/Application Support/Arlowe/settings.json` once at startup — the App doesn't have to be running — and
/// uses this value to decide which tools to advertise and what to say when the model asks what it's allowed to do.
///
/// Live permission changes (user flips a toggle in the panel while the MCP server is running) land in 16.10: the
/// server will subscribe to API SSE events, rebuild this context, and emit `notifications/tools/list_changed`.
struct MCPToolContext: Sendable {
    /// The settings-file URL. Defaults to the same path the App writes to.
    let settingsURL: URL
    /// The master + per-tier flags as read from disk.
    let settings: MCPSettings
    /// Handle on the running App. The live wiring talks to `~/Library/Application Support/Arlowe/ctl.sock`; tests
    /// pass a fake that returns a baked `API.State` so each tool can be exercised without a socket.
    let appClient: MCPAppClient

    init(
        settingsURL: URL = MCPToolContext.defaultSettingsURL,
        settings: MCPSettings,
        appClient: MCPAppClient = .live()
    ) {
        self.settingsURL = settingsURL
        self.settings = settings
        self.appClient = appClient
    }

    /// `~/Library/Application Support/Arlowe/settings.json`. Mirrors `RulesStore.defaultFileURL`, duplicated here so
    /// the MCP target has no dependency on App/.
    static var defaultSettingsURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Arlowe", directoryHint: .isDirectory)
            .appending(path: "settings.json")
    }

    /// Reads the current `mcp` object from disk. Returns all-false defaults on any error — `arlowe mcp serve` then
    /// refuses to start the same way it would with master explicitly off.
    static func fromDisk(settingsURL: URL = MCPToolContext.defaultSettingsURL) -> MCPToolContext {
        MCPToolContext(settingsURL: settingsURL, settings: MCPSettings.read(from: settingsURL))
    }

    func reloadingSettings() -> MCPToolContext {
        MCPToolContext(settingsURL: settingsURL, settings: MCPSettings.read(from: settingsURL), appClient: appClient)
    }
}
