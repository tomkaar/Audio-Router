import Foundation

/// Changes to a rule and its destinations (the devices an app plays on), shared by the API routes and the menu bar panel
/// so both follow the same rules: an added device must be connected and starts at full volume, a level change works
/// while a device is unplugged, and removing the last device removes the rule (a rule without destinations is no
/// rule). Every change is saved, then reconciled at once, so a caller sees the new destination's real status.
extension AppModel {
    /// The rule's key in the store for `bundleID`, ignoring case (bundle IDs aren't case-sensitive in practice, and a
    /// client may spell one differently than the app reported it).
    func existingRuleKey(for bundleID: String) -> String? {
        store.rules.keys.first { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    /// Plays the app on `output`: only there, or with `adding` also there. The device must be connected. An app without a
    /// rule gets one, at full volume.
    /// - Parameter appName: the name to remember for when the app isn't running, if the rule has none.
    ///   nil: the running app's.
    /// - Returns: the rule as saved.
    @discardableResult
    public func routeApp(bundleID: String, output: Rule.Output, adding: Bool,
                         appName: String? = nil) throws(RuleChangeError) -> Rule {
        try requireConnected(output)
        let appName = appName ?? processes.app(withBundleID: bundleID)?.name
        var rule: Rule
        if let key = existingRuleKey(for: bundleID), let existing = store.rules[key] {
            rule = existing
            rule.appName = existing.appName ?? appName
            if !adding {
                rule.playOnly(on: output)
            } else if existing.destination(for: output) == nil {
                rule.set(Rule.Destination(output: output))
            }
        } else {
            rule = Rule(bundleID: bundleID, output: output, appName: appName)
        }
        try save { try store.upsert(rule) }
        return rule
    }

    /// Changes the rule's *main* destination, or makes the rule. What's nil keeps its value, and extra destinations stay
    /// as they are: what `PUT /v1/rules/{bundleId}` has always done, for clients that only know one device.
    /// - Returns: the rule as saved.
    @discardableResult
    public func setMainDestination(bundleID: String, output: Rule.Output?, appName: String? = nil, volume: Double? = nil,
                            muted: Bool? = nil) throws(RuleChangeError) -> Rule {
        // Only what's asked for now: a rule already on an unplugged device can still change its level.
        if let output { try requireConnected(output) }
        let key = existingRuleKey(for: bundleID) ?? bundleID
        let existing = store.rules[key]
        guard let output = output ?? existing?.output else { throw .outputNeeded(bundleID) }
        let rule = Rule(
            bundleID: key,
            output: output,
            appName: appName ?? existing?.appName ?? processes.app(withBundleID: key)?.name,
            helperBundleIDs: existing?.helperBundleIDs ?? [],
            volume: volume ?? existing?.volume ?? 1,
            muted: muted ?? existing?.muted ?? false,
            extraDestinations: Array(existing?.extraDestinations ?? [])
        )
        try save { try store.upsert(rule) }
        return rule
    }

    /// Sets the app's volume on the devices `target` names, in one change, and unmutes it there.
    /// - Parameter createRule: for an app without a rule, make one that follows the system default, so there is a volume
    ///   to set. Off (or with `.one`): `ruleNotFound`.
    /// - Parameter appName: the new rule's name, as in `routeApp`.
    /// - Returns: the rule as saved.
    @discardableResult
    public func setAppVolume(_ volume: Double, bundleID: String, on target: VolumeTarget = .onlyDevice,
                             createRule: Bool = false, appName: String? = nil) throws(RuleChangeError) -> Rule {
        guard let key = existingRuleKey(for: bundleID), var rule = store.rules[key] else {
            if case .one = target { throw .ruleNotFound(bundleID) }
            guard createRule else { throw .ruleNotFound(bundleID) }
            let rule = Rule(bundleID: bundleID, output: .systemDefault,
                            appName: appName ?? processes.app(withBundleID: bundleID)?.name, volume: volume)
            try save { try store.upsert(rule) }
            return rule
        }
        switch target {
        case .onlyDevice:
            guard rule.destinations.count == 1 else { throw .severalDevices(bundleID, rule.destinations.count) }
            rule.setVolume(volume)
        case .one(let output):
            guard rule.destination(for: output) != nil else { throw .destinationNotFound(bundleID, output) }
            rule.setVolume(volume, on: output)
        case .every:
            rule.setVolume(volume)
        }
        try save { try store.upsert(rule) }
        return rule
    }

    /// Mutes or unmutes the app on every device it plays on, in one change: it's silent everywhere or nowhere, never
    /// halfway. Its volumes stay as they are. (One device only: `setDestination`.)
    /// - Parameter createRule: for an app without a rule, make one that follows the system default, so there is
    ///   something to mute. Off: `ruleNotFound`.
    /// - Parameter appName: the new rule's name, as in `routeApp`.
    /// - Returns: the rule as saved.
    @discardableResult
    public func setAppMuted(_ muted: Bool, bundleID: String, createRule: Bool = false,
                            appName: String? = nil) throws(RuleChangeError) -> Rule {
        var rule: Rule
        if let key = existingRuleKey(for: bundleID), let existing = store.rules[key] {
            rule = existing
            rule.setMuted(muted)
        } else if createRule {
            rule = Rule(bundleID: bundleID, output: .systemDefault,
                        appName: appName ?? processes.app(withBundleID: bundleID)?.name, muted: muted)
        } else {
            throw .ruleNotFound(bundleID)
        }
        try save { try store.upsert(rule) }
        return rule
    }

    /// Also plays the app on `output`, or changes its level there. What's nil keeps its value; a new destination
    /// starts at full volume, unmuted. The rule must exist ("also" needs something to add to).
    /// - Returns: the rule as saved.
    @discardableResult
    public func setDestination(bundleID: String, output: Rule.Output, volume: Double? = nil,
                        muted: Bool? = nil) throws(RuleChangeError) -> Rule {
        guard let key = existingRuleKey(for: bundleID), var rule = store.rules[key] else {
            throw .ruleNotFound(bundleID)
        }
        let existing = rule.destination(for: output)
        // A *new* device must be connected (a typo'd UID would wait forever), while changing the level of one that's
        // already there also works while it's unplugged.
        if existing == nil { try requireConnected(output) }
        rule.set(Rule.Destination(output: output,
                                  volume: volume ?? existing?.volume ?? 1,
                                  muted: muted ?? existing?.muted ?? false))
        try save { try store.upsert(rule) }
        return rule
    }

    /// Stops playing the app on `output`; the others play on. Removing the last one removes the rule. Removing what
    /// isn't there does nothing.
    public func removeDestination(bundleID: String, output: Rule.Output) throws(RuleChangeError) {
        guard let key = existingRuleKey(for: bundleID), var rule = store.rules[key],
              rule.destination(for: output) != nil else { return }
        if rule.remove(output) {
            try save { try store.upsert(rule) }
        } else {
            try save { try store.remove(bundleID: key) }  // it was the only one
        }
    }

    /// Stops routing the app: it plays where macOS sends it again. Removing a rule that isn't there does nothing.
    public func removeRule(bundleID: String) throws(RuleChangeError) {
        guard let key = existingRuleKey(for: bundleID) else { return }
        try save { try store.remove(bundleID: key) }
    }

    // MARK: Menu bar panel

    /// The panel's slider for one device of a routed app, while it's dragged: the app plays at the new level at once,
    /// but settings.json is written only by `saveDestinationVolume` when the drag ends (see `RulesStore.preview`). Unmutes a muted
    /// destination, like the device slider.
    public func setDestinationVolume(_ volume: Double, bundleID: String, output: Rule.Output) throws(RuleChangeError) {
        guard let key = existingRuleKey(for: bundleID), let rule = store.rules[key],
              rule.destination(for: output) != nil else {
            throw .destinationNotFound(bundleID, output)
        }
        var changed = rule
        changed.setVolume(volume, on: output)
        guard changed != rule else { return }
        store.preview(changed)
    }

    /// The drag ended: writes the level `setDestinationVolume` set.
    public func saveDestinationVolume() throws {
        try store.save()
    }

    /// The panel's mute button for one device of a routed app.
    public func toggleDestinationMute(bundleID: String, output: Rule.Output) throws(RuleChangeError) {
        guard let key = existingRuleKey(for: bundleID), let destination = store.rules[key]?.destination(for: output) else {
            throw .destinationNotFound(bundleID, output)
        }
        try setDestination(bundleID: bundleID, output: output, muted: !destination.muted)
    }

    /// The panel's device checklist: a checked device is removed, an unchecked one added (at full volume).
    public func toggleDestination(bundleID: String, output: Rule.Output) throws(RuleChangeError) {
        guard let key = existingRuleKey(for: bundleID), let rule = store.rules[key] else {
            throw .ruleNotFound(bundleID)
        }
        if rule.destination(for: output) != nil {
            try removeDestination(bundleID: bundleID, output: output)
        } else {
            try setDestination(bundleID: bundleID, output: output)
        }
    }

    // MARK: Private

    /// Route only to what's connected: a typo'd UID would otherwise sit at "device-missing" forever.
    private func requireConnected(_ output: Rule.Output) throws(RuleChangeError) {
        if case .device(let uid) = output, devices.device(withUID: uid) == nil { throw .deviceNotFound(uid) }
    }

    private func save(_ change: () throws -> Void) throws(RuleChangeError) {
        do {
            try change()
        } catch {
            throw .saveFailed(error.localizedDescription)
        }
        reconcileNow()
    }
}

/// Which of an app's devices a volume change is for.
public enum VolumeTarget: Equatable {
    /// The one device it plays on. With several it's refused: a split like 80/40 was chosen on purpose, so the caller
    /// has to say which, or all.
    case onlyDevice
    case one(Rule.Output)
    case every
}

/// Why a change to a rule's destinations didn't happen. The API turns each into its error code.
public enum RuleChangeError: Error, Equatable, CustomStringConvertible {
    /// No rule for this app (removed from elsewhere, or never made).
    case ruleNotFound(String)
    /// The rule doesn't play on that device (removed from elsewhere while the panel was open).
    case destinationNotFound(String, Rule.Output)
    /// A volume for an app on this many devices, without saying which.
    case severalDevices(String, Int)
    /// A new rule without saying where the app should play.
    case outputNeeded(String)
    /// Adding a device that isn't connected.
    case deviceNotFound(String)
    case saveFailed(String)

    public var description: String {
        switch self {
        case .ruleNotFound(let bundleID): "No rule for \(bundleID)"
        case .destinationNotFound(let bundleID, let output): "\(bundleID) doesn't play on \(output.description)"
        case .severalDevices(let bundleID, let count): "\(bundleID) plays on \(count) devices"
        case .outputNeeded(let bundleID): "\(bundleID) has no rule yet, so it needs a device"
        case .deviceNotFound(let uid): "No connected output device with UID \(uid)"
        case .saveFailed(let message): "Couldn't save settings.json: \(message)"
        }
    }
}
