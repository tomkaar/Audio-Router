import ArloweCore

/// Which face Arlowe shows (see `ArloweMood`), for the menu bar icon and the panel header.
///
/// Everything read here is observed (both models, both monitors, Router, the permission, the store and each
/// device's `DeviceVolumeControl` are all @Observable), so a view that shows `arloweMood` redraws when any of it
/// changes: no timer of its own.
extension PanelModel {
    var arloweMood: ArloweMood { ArloweMood.pick(arloweSignals) }

    var arloweSignals: ArloweMood.Signals {
        let playing = app.processes.playingApps
        return ArloweMood.Signals(
            needsAttention: needsAttention,
            isStarting: apiState == .notStarted,
            hasOutput: app.devices.defaultOutputUID != nil,
            isPlaying: !playing.isEmpty,
            isAudible: playing.contains { isAudible($0.identity.bundleID) }
        )
    }

    /// The panel's warnings (StatusMenu's `notices`) plus a failed API, which only the ⋯ menu shows. Not the blue
    /// update notice: a new version isn't a problem.
    private var needsAttention: Bool {
        if app.permission.status != .granted { return true }
        if case .failed = apiState { return true }
        if app.store.activeAudioDevice != nil, app.volumeKeys == .needsAccessibility || app.volumeKeys == .tapFailed { return true }
        return app.store.loadError != nil || app.devices.lastError != nil
    }

    /// Whether a playing app can be heard anywhere. Follows its audio: a routed app plays on its rule's destinations
    /// (the ones the Router reports active), each heard if neither the rule's own level nor the device is muted or at
    /// zero. An app with no rule, or whose rule isn't routing right now (device missing, no permission, an error),
    /// plays untapped on the default output.
    private func isAudible(_ bundleID: String) -> Bool {
        Self.devicesCarrying(rule: app.store.rules[bundleID],
                             statuses: app.router.destinationStatuses[bundleID] ?? [:],
                             defaultOutputUID: app.devices.defaultOutputUID)
            .contains(where: deviceIsAudible)
    }

    /// The devices a playing app is heard on, as far as its rule goes (the devices' own mute is checked after): its
    /// rule's active destinations that the rule doesn't mute or turn to zero, or the default output when nothing
    /// routes it. Empty when every routed destination is silenced by the rule. Pure, for the tests.
    nonisolated static func devicesCarrying(rule: Rule?, statuses: [Rule.Output: RuleStatus], defaultOutputUID: String?) -> [String] {
        let routed = rule?.destinations.filter { statuses[$0.output] == .active } ?? []
        guard !routed.isEmpty else { return defaultOutputUID.map { [$0] } ?? [] }
        return routed
            .filter { !$0.muted && $0.volume > 0 }
            .compactMap { $0.output.resolvedUID(defaultOutputUID: defaultOutputUID) }
    }

    /// A device's own mute and level. Zero counts as muted, like macOS's own volume icon. Unknown (its watcher is
    /// still resolving, or it has no volume control, like most HDMI outputs) counts as audible: better to show
    /// listening than to claim silence we can't see.
    private func deviceIsAudible(_ uid: String) -> Bool {
        guard let level = app.deviceLevel(uid: uid) else { return true }
        return level.muted != true && level.volume != 0
    }
}
