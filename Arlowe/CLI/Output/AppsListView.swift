import ArloweContracts

/// `arlowe apps list`: routed and playing apps (or every audio app, with `--all`).
///
/// ```
/// APP      BUNDLE ID           STATE        ROUTE
/// Music    com.apple.Music     not running  default (MacBook Pro Speakers) muted
/// Spotify  com.spotify.client  ▶ playing    AirPods Pro 80%, Desk Speakers 40%
/// ```
enum AppsListView {
    static func lines(_ rows: [AppRow], all: Bool, style: Style) -> [String] {
        guard !rows.isEmpty else {
            return [all ? "No audio apps right now." : "No routed or playing apps. Use --all to see every audio app."]
        }
        let table = Table(header: ["APP", "BUNDLE ID", "STATE", "ROUTE"], rows: rows.map { row in
            [
                Table.Cell(Terminal.escaped(row.name), .bold),
                Table.Cell(Terminal.escaped(row.bundleId), .dim),
                state(row, style: style),
                Table.Cell(Terminal.escaped(row.rule.map(LevelText.route) ?? style.none)),
            ]
        })
        return table.render(style)
    }

    private static func state(_ row: AppRow, style: Style) -> Table.Cell {
        if row.isPlaying { return Table.Cell(style.playing, .green) }
        if row.isRunning { return Table.Cell("silent") }
        return Table.Cell("not running", .dim)
    }

    /// `--json`: the API's own entries for what's listed: `apps` (the running ones listed) and `rules` (all of them,
    /// since every routed app is listed).
    struct JSON: Encodable {
        let apps: [API.App]
        let rules: [API.Rule]
    }

    static func json(_ rows: [AppRow], state: API.State) -> JSON {
        let listed = Set(rows.map { $0.bundleId.lowercased() })
        return JSON(apps: state.apps.filter { listed.contains($0.bundleId.lowercased()) }, rules: state.rules)
    }
}
