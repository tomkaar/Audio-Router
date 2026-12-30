import ArloweContracts

/// One row of `arlowe apps list`: an app that's routed, running, or both.
struct AppRow: Equatable {
    let bundleId: String
    let name: String
    /// Has audio processes right now (in `apps[]`).
    let isRunning: Bool
    let isPlaying: Bool
    let rule: API.Rule?
}

/// Which apps `arlowe apps list` shows (decision 14.4a): routed apps (running or not) and apps playing now, like
/// Raycast's top sections; `all` adds every other audio process (the system's daemons too). Only the list is
/// filtered: names are matched against everything (14.5).
enum AppsSelection {
    static func rows(in state: API.State, all: Bool) -> [AppRow] {
        let appsByID = Dictionary(state.apps.map { ($0.bundleId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var rows: [AppRow] = state.rules.map { rule in
            let app = appsByID[rule.bundleId.lowercased()]
            return AppRow(bundleId: rule.bundleId, name: rule.appName ?? app?.name ?? rule.bundleId,
                          isRunning: app != nil, isPlaying: app?.isPlaying ?? false, rule: rule)
        }
        let ruled = Set(state.rules.map { $0.bundleId.lowercased() })
        for app in state.apps where !ruled.contains(app.bundleId.lowercased()) && (all || app.isPlaying) {
            rows.append(AppRow(bundleId: app.bundleId, name: app.name, isRunning: true, isPlaying: app.isPlaying,
                               rule: nil))
        }
        return rows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
