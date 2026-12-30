import ArloweContracts
import Foundation

/// Tab completion of app and device names (decision Q16). The shell runs the tool to ask for candidates as you press
/// Tab, so this must never get in the way:
/// - it never starts the app (an override of Q13: no socket, no candidates),
/// - it gives up after `timeout` (a stuck app never freezes the shell),
/// - it prints nothing but candidates (on any failure: none).
///
/// The candidates are plain names; ArgumentParser quotes them for the shell ("AirPods Pro"). The shell keeps those
/// that start with what was typed.
enum Completions {
    static let timeout: TimeInterval = 0.3

    // MARK: For ArgumentParser's `.custom` (words, index of the word being completed, its typed prefix)

    @Sendable static func apps(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { appNames(in: $0, routedOnly: false) } ?? []
    }

    @Sendable static func routedApps(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { appNames(in: $0, routedOnly: true) } ?? []
    }

    @Sendable static func devices(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { deviceNames(in: $0, includingDefault: true) } ?? []
    }

    /// For `devices default`: "make the default the default" means nothing, so no `default` here.
    @Sendable static func devicesWithoutDefault(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { deviceNames(in: $0, includingDefault: false) } ?? []
    }

    /// For `devices hide`: connected outputs not hidden yet.
    @Sendable static func hideableDevices(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { unique($0.devices.filter { !$0.isHidden }.map(\.name)) } ?? []
    }

    /// For `devices show`: the hidden ones, unplugged ones too.
    @Sendable static func hiddenDevices(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { hiddenNames($0.hiddenDevices) } ?? []
    }

    /// For `devices rename`: every connected output, hidden ones too.
    @Sendable static func allDevices(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { unique(DevicesSelection.devices(in: $0, all: true).map(\.name)) } ?? []
    }

    /// For the input commands that take `default`: inputs as `inputs list` shows them, then `default`.
    @Sendable static func inputs(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { inputNames(in: $0, includingDefault: true) } ?? []
    }

    /// For `inputs default`.
    @Sendable static func inputsWithoutDefault(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { inputNames(in: $0, includingDefault: false) } ?? []
    }

    /// For `inputs hide`: connected inputs not hidden yet.
    @Sendable static func hideableInputs(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { unique($0.inputDevices.filter { !$0.isHidden }.map(\.name)) } ?? []
    }

    /// For `inputs show`: the hidden ones, unplugged ones too.
    @Sendable static func hiddenInputs(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { hiddenNames($0.hiddenInputs) } ?? []
    }

    /// For `inputs rename`: every connected input.
    @Sendable static func allInputs(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        state().map { unique(InputsSelection.inputs(in: $0, all: true).map(\.name)) } ?? []
    }

    /// For `--device` on an app command: the devices of the app named earlier on the line.
    @Sendable static func appDestinations(_ words: [String], _ index: Int, _ prefix: String) -> [String] {
        guard let app = appWord(in: words), let state = state() else { return [] }
        return destinationNames(of: app, in: state)
    }

    // MARK: Pure

    /// Every app the commands can name: routed ones (also when not running) and every app with audio. `routedOnly`
    /// for `unroute`.
    static func appNames(in state: API.State, routedOnly: Bool) -> [String] {
        unique(AppsSelection.rows(in: state, all: true).filter { !routedOnly || $0.rule != nil }.map(\.name))
    }

    /// Outputs as the lists show them (hidden ones left out, decision Q16), then `default`.
    static func deviceNames(in state: API.State, includingDefault: Bool) -> [String] {
        unique(DevicesSelection.devices(in: state, all: false).map(\.name) + (includingDefault ? ["default"] : []))
    }

    /// Inputs as `inputs list` shows them (hidden ones left out), then `default`.
    static func inputNames(in state: API.State, includingDefault: Bool) -> [String] {
        unique(InputsSelection.inputs(in: state, all: false).map(\.name) + (includingDefault ? ["default"] : []))
    }

    /// Hidden devices by the name the app knows (the remembered one while unplugged), else their UID.
    static func hiddenNames(_ hidden: [API.HiddenDevice]) -> [String] {
        unique(hidden.map { $0.deviceName ?? $0.deviceUID })
    }

    /// The names `--device` accepts for this app: its devices' names, `default` for one that follows the default.
    static func destinationNames(of appQuery: String, in state: API.State) -> [String] {
        guard let app = try? Targets.app(appQuery, in: state), let rule = app.rule else { return [] }
        return unique(rule.destinations.map { $0.followsSystemDefault ? "default" : $0.deviceName ?? $0.deviceUID ?? "" }
            .filter { !$0.isEmpty })
    }

    /// The `<app>` of an app command in the shell's words: the first argument after `apps <subcommand>` that isn't an
    /// option or an option's value. `["arlowe", "apps", "volume", "spot", "50", "--device", ""]` → `"spot"`.
    static func appWord(in words: [String]) -> String? {
        guard let apps = words.firstIndex(of: "apps"), apps + 2 <= words.count else { return nil }
        var index = apps + 2  // after the subcommand
        while index < words.count {
            let word = words[index]
            if word == "--device" { index += 2; continue }  // the option and its value
            if word.hasPrefix("-") { index += 1; continue }
            let unquoted = unquote(word)
            return unquoted.isEmpty ? nil : unquoted
        }
        return nil
    }

    /// A shell word as typed (`"AirPods Pro"`, `'Spotify'`, `AirPods\ Pro`) → the text it stands for.
    static func unquote(_ word: String) -> String {
        if word.count >= 2, let first = word.first, first == "\"" || first == "'", word.last == first {
            return String(word.dropFirst().dropLast())
        }
        if let first = word.first, first == "\"" || first == "'" { return String(word.dropFirst()) }  // still typing
        return word.replacingOccurrences(of: "\\ ", with: " ")
    }

    // MARK: Live

    /// The state, or nil: not running, too slow, or anything else. Never starts the app.
    static func state(client: APIClient = APIClient(timeout: timeout)) -> API.State? {
        guard let json = try? client.request("GET", "/v1/state") else { return nil }
        return try? JSONDecoder().decode(API.State.self, from: json)
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}
