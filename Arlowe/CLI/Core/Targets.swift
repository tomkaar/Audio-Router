import ArloweContracts

/// The app a command acts on, found by `Targets.app`.
struct AppTarget: Equatable {
    let bundleId: String
    let name: String
    let rule: API.Rule?
}

/// A device to route to: a connected output, or the system default (which follows whatever that is).
enum DeviceTarget: Equatable {
    case device(uid: String, name: String)
    case systemDefault(currentName: String?)

    /// The `{device}` path segment of the destination routes: a UID, or `default`.
    var ref: String {
        switch self {
        case .device(let uid, _): uid
        case .systemDefault: "default"
        }
    }

    var displayName: String {
        switch self {
        case .device(_, let name): name
        case .systemDefault(let current): current.map { "the system default (\($0))" } ?? "the system default"
        }
    }

    func isSame(as destination: API.Destination) -> Bool {
        switch self {
        case .device(let uid, _): !destination.followsSystemDefault && destination.deviceUID == uid
        case .systemDefault: destination.followsSystemDefault
        }
    }
}

extension API.Destination {
    /// How requests name it: its UID, or `default` (as `DeviceTarget.ref`).
    var ref: String { followsSystemDefault ? "default" : deviceUID ?? "" }
}

/// A device `show` can name: a connected one, or a hidden one that's unplugged (known only by its UID and the name
/// Arlowe remembered).
struct ListedDevice: Equatable {
    let uid: String
    let name: String
    let isHidden: Bool
}

/// Names on the command line → what they mean in the current state, or `CLIError.notFound`/`.ambiguous` (exit 2).
enum Targets {
    /// Routed apps (running or not) and every audio app. A name that matches none but looks like a bundle ID is taken
    /// as one, unchecked (decision Q7): that's how to route an app before it runs.
    static func app(_ query: String, in state: API.State) throws -> AppTarget {
        let rows = AppsSelection.rows(in: state, all: true)
        let candidates = rows.map { row in
            let names = [row.name] + state.apps.filter { $0.bundleId.lowercased() == row.bundleId.lowercased() }.map(\.name)
            return Resolver.Candidate(value: AppTarget(bundleId: row.bundleId, name: row.name, rule: row.rule),
                                      ids: [row.bundleId], names: names, label: row.name)
        }
        switch Resolver.match(query, in: candidates) {
        case .one(let app):
            return app
        case .many(let labels):
            throw CLIError.ambiguous("\"\(query)\" matches \(labels.count) apps: \(Words.list(labels)). Be more specific or use the bundle ID.")
        case .none:
            if looksLikeBundleID(query) { return AppTarget(bundleId: query, name: query, rule: nil) }
            let known = AppsSelection.rows(in: state, all: false).map(\.name)
            let hint = known.isEmpty ? "" : " Routed or playing now: \(Words.list(known))."
            throw CLIError.notFound("No app named \"\(query)\".\(hint) For an app that isn't running, use its bundle ID.")
        }
    }

    /// A connected output device (hidden ones too: hiding only keeps them out of lists), or `default`.
    static func device(_ query: String, in state: API.State) throws -> DeviceTarget {
        let defaultName = state.devices.first(where: \.isDefault)?.name
        var candidates = state.devices.map { device in
            Resolver.Candidate(value: DeviceTarget.device(uid: device.uid, name: device.name), ids: [device.uid],
                               names: [device.name, device.systemName], label: device.name)
        }
        candidates.append(Resolver.Candidate(value: .systemDefault(currentName: defaultName), ids: ["default"],
                                             names: [], label: "default"))
        switch Resolver.match(query, in: candidates) {
        case .one(let device):
            return device
        case .many(let labels):
            throw CLIError.ambiguous("\"\(query)\" matches \(labels.count) devices: \(Words.list(labels)). Be more specific or use the UID.")
        case .none:
            let names = DevicesSelection.devices(in: state, all: false).map(\.name)
            throw CLIError.notFound("No device named \"\(query)\". Devices: \(Words.list(names + ["default"])).")
        }
    }

    /// A connected output for the `devices` commands, matched like `device`; `default` is whichever device is the
    /// default output now.
    static func outputDevice(_ query: String, in state: API.State) throws -> API.Device {
        let found: API.Device?
        switch try device(query, in: state) {
        case .device(let uid, _): found = state.devices.first { $0.uid == uid }
        case .systemDefault: found = state.devices.first(where: \.isDefault)
        }
        guard let found else { throw CLIError.notFound("There's no default output device right now.") }
        return found
    }

    /// A connected input for the `inputs` commands (hidden ones too), matched like outputs; `default` is whichever
    /// input is the default now.
    static func inputDevice(_ query: String, in state: API.State) throws -> API.Device {
        let defaultInput = state.inputDevices.first(where: \.isDefault)
        var candidates = state.inputDevices.map { input in
            Resolver.Candidate(value: Optional(input), ids: [input.uid], names: [input.name, input.systemName],
                               label: input.name)
        }
        candidates.append(Resolver.Candidate(value: nil, ids: ["default"], names: [], label: "default"))
        switch Resolver.match(query, in: candidates) {
        case .one(let input?):
            return input
        case .one(nil):
            guard let defaultInput else { throw CLIError.notFound("There's no default input device right now.") }
            return defaultInput
        case .many(let labels):
            throw CLIError.ambiguous("\"\(query)\" matches \(labels.count) inputs: \(Words.list(labels)). Be more specific or use the UID.")
        case .none:
            let names = InputsSelection.inputs(in: state, all: false).map(\.name)
            throw CLIError.notFound("No input named \"\(query)\". Inputs: \(Words.list(names + ["default"])).")
        }
    }

    /// For `show`: every connected device of `devices` (outputs or inputs), plus the `hidden` ones that are unplugged,
    /// so a device can be shown again without plugging it in. `kind` names them in messages ("device", "input").
    static func listedDevice(_ query: String, devices: [API.Device], hidden: [API.HiddenDevice], kind: String) throws
        -> ListedDevice {
        let connected = devices.map { device in
            Resolver.Candidate(value: ListedDevice(uid: device.uid, name: device.name, isHidden: device.isHidden),
                               ids: [device.uid], names: [device.name, device.systemName], label: device.name)
        }
        let unplugged = hidden.filter { entry in !entry.isConnected && !devices.contains { $0.uid == entry.deviceUID } }
            .map { entry in
                let name = entry.deviceName ?? entry.deviceUID
                return Resolver.Candidate(value: ListedDevice(uid: entry.deviceUID, name: name, isHidden: true),
                                          ids: [entry.deviceUID], names: [name], label: "\(name) (unplugged)")
            }
        let candidates = connected + unplugged
        switch Resolver.match(query, in: candidates) {
        case .one(let device):
            return device
        case .many(let labels):
            throw CLIError.ambiguous("\"\(query)\" matches \(labels.count) \(kind)s: \(Words.list(labels)). Be more specific or use the UID.")
        case .none:
            let hiddenNames = candidates.filter(\.value.isHidden).map(\.label)
            let hint = hiddenNames.isEmpty ? " No \(kind) is hidden." : " Hidden: \(Words.list(hiddenNames))."
            throw CLIError.notFound("No \(kind) named \"\(query)\".\(hint)")
        }
    }

    /// One of the devices an app's rule plays on (`--device`), matched among those only.
    static func destination(_ query: String, of app: AppTarget) throws -> API.Destination {
        guard let rule = app.rule else {
            throw CLIError.notFound("\(app.name) isn't routed, so it plays on no device of its own. Leave out --device.")
        }
        let candidates = rule.destinations.map { destination in
            Resolver.Candidate(value: destination,
                               ids: destination.followsSystemDefault ? ["default"] : [destination.deviceUID ?? ""],
                               names: destination.deviceName.map { [$0] } ?? [],
                               label: LevelText.destinationName(destination))
        }
        switch Resolver.match(query, in: candidates) {
        case .one(let destination):
            return destination
        case .many(let labels):
            throw CLIError.ambiguous("\"\(query)\" matches \(labels.count) of \(app.name)'s devices: \(Words.list(labels)).")
        case .none:
            throw CLIError.notFound("\(app.name) doesn't play on \"\(query)\". It plays on \(Words.list(candidates.map(\.label))).")
        }
    }

    /// `com.example.app`: two or more dot-separated parts of letters, digits, `-` and `_` (what the API accepts).
    static func looksLikeBundleID(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(allowed.contains) }
    }
}
