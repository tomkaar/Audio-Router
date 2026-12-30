@testable import Arlowe
@testable import ArloweCore

/// Test double for `SettingsStorage`: keeps what's saved in memory, and can be told to fail.
@MainActor
final class FakeSettingsStorage: SettingsStorage {
    struct SaveFailure: Error {}

    /// What was saved last: what the next launch would load.
    private(set) var saved: SavedState
    private(set) var saveCount = 0
    var failsToSave = false
    var loadError: SettingsLoadError?

    init(_ saved: SavedState = SavedState()) {
        self.saved = saved
    }

    func load() throws(SettingsLoadError) -> SavedState {
        if let loadError { throw loadError }
        return saved
    }

    func save(_ state: SavedState) throws {
        if failsToSave { throw SaveFailure() }
        saved = state
        saveCount += 1
    }
}
