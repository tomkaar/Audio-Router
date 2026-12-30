import ArloweCore

/// The user's preferences, shared by the panel and the API.
extension AppModel {
    /// Changes what `change` sets and keeps the rest. Saved; the same settings again don't write.
    func changeSettings(_ change: (inout Settings) -> Void) throws {
        var updated = store.settings
        change(&updated)
        try store.setSettings(updated)
    }
}
