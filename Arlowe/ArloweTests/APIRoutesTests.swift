import ArloweContracts
import CoreAudio
import Foundation
import Testing
@testable import Arlowe

/// The routes, called the way the server calls them: raw HTTP text → parser → `APIServer.handle`. No socket (that's
/// SocketServerTests); FakeBackend instead of real taps; a temporary settings.json.
@MainActor
struct APIRoutesTests {
    let backend = FakeBackend()
    let systemVolume = FakeDeviceVolume()
    let activeVolume = FakeDeviceVolume(target: nil, current: nil)
    let accessibility = FakeAccessibility()
    let keyTap = FakeVolumeKeyTap()
    let inputWrites = DeviceWrites()
    let outputWrites = DeviceWrites()
    let model: AppModel
    let api: APIServer
    let speakers: AudioDevice

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "APIRoutesTests-\(UUID().uuidString)")
        model = AppModel(
            permission: AudioCapturePermission(preflight: { 0 }),
            store: RulesStore(fileURL: folder.appending(path: "settings.json")),
            backend: backend,
            systemVolume: systemVolume,
            activeDeviceVolume: activeVolume,
            accessibility: accessibility.permission(),
            keyTap: keyTap,
            // Every device at 25%, unmuted: predictable, whatever the real devices are set to.
            deviceVolume: { target in
                guard case .device(let uid) = target else { return FakeDeviceVolume(target: target, current: nil) }
                return FakeDeviceVolume(target: target, current: DeviceVolume(deviceUID: uid, deviceName: uid,
                                                                             volume: 0.25, muted: false))
            },
            // Every input at 50%, unmuted; a test must never change the real mic or the real default input.
            inputVolume: { uid in
                FakeDeviceVolume(target: .device(uid: uid),
                                 current: DeviceVolume(deviceUID: uid, deviceName: uid, volume: 0.5, muted: false))
            },
            writeDefaultInput: { [inputWrites] id in inputWrites.ids.append(id) },
            // Nor the real default output.
            writeDefaultOutput: { [outputWrites] id in outputWrites.ids.append(id) }
        )
        api = APIServer(model: model)  // never started: no socket
        model.start(requestPermission: false, permissionPollInterval: nil)
        // The default output: certainly connected, so routable.
        let uid = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()
        speakers = try #require(model.devices.device(withUID: uid))
    }

    func call(_ method: String, _ path: String, body: String? = nil) throws -> HTTPResponse {
        var raw = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\n"
        if let body { raw += "Content-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n" }
        raw += "\r\n" + (body ?? "")
        var parser = HTTPRequestParser()
        guard case .complete(let request) = parser.append(Data(raw.utf8)) else {
            Issue.record("test request didn't parse: \(raw)")
            throw CancellationError()
        }
        return api.handle(request)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ response: HTTPResponse) throws -> T {
        try JSONDecoder().decode(type, from: response.body)
    }

    private func errorCode(_ response: HTTPResponse) -> String? {
        (try? decode(APIErrorBody.self, response))?.error.code
    }

    private func putBody(_ uid: String, appName: String? = nil) -> String {
        appName.map { #"{"deviceUID":"\#(uid)","appName":"\#($0)"}"# } ?? #"{"deviceUID":"\#(uid)"}"#
    }

    // MARK: GET /v1/state

    @Test func stateDescribesEverything() throws {
        let response = try call("GET", "/v1/state")
        #expect(response.status == .ok)
        let state = try decode(API.State.self, response)
        #expect(state.version == AppEnvironment.version)
        #expect(state.permission == "granted")
        #expect(state.devices.contains { $0.uid == speakers.uid && $0.isDefault })
        #expect(state.devices.filter(\.isDefault).count == 1)
        #expect(state.rules.isEmpty)
    }

    /// Every connected device has its own level in the list, from its own watcher; a device without a volume control
    /// (or a watcher that reads another device) has none.
    @Test func everyDeviceHasItsOwnLevel() throws {
        let state = try decode(API.State.self, try call("GET", "/v1/state"))
        #expect(!state.devices.isEmpty)
        #expect(state.devices.allSatisfy { $0.volume == 0.25 && $0.muted == false })
        #expect(Set(model.deviceVolumes.keys) == Set(state.devices.map(\.uid)))
        #expect(model.deviceVolumes.values.allSatisfy { if case .device = $0.target { true } else { false } })

        let watcher = try #require(model.deviceVolumes[speakers.uid] as? FakeDeviceVolume)
        watcher.current = DeviceVolume(deviceUID: speakers.uid, deviceName: "S", volume: nil, muted: true)
        let noVolume = try decode(API.State.self, try call("GET", "/v1/state")).devices.first { $0.uid == speakers.uid }
        #expect(noVolume?.volume == nil)
        #expect(noVolume?.muted == true)

        watcher.current = DeviceVolume(deviceUID: "SomethingElse", deviceName: "X", volume: 0.9, muted: false)
        let other = try decode(API.State.self, try call("GET", "/v1/state")).devices.first { $0.uid == speakers.uid }
        #expect(other?.volume == nil)
    }

    /// The field names are the contract with Raycast: pin them, so a rename can't slip through.
    @Test func jsonFieldNamesAreTheContract() throws {
        _ = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        let json = try #require(try JSONSerialization.jsonObject(with: call("GET", "/v1/state").body) as? [String: Any])
        #expect(Set(json.keys) == ["version", "permission", "devices", "apps", "rules", "systemVolume", "hiddenDevices",
                                   "settings", "inputDevices", "hiddenInputs"])
        if let input = (json["inputDevices"] as? [[String: Any]])?.first {  // the same shape as an output
            #expect(Set(input.keys) == ["uid", "name", "systemName", "transport", "isDefault", "volume", "muted",
                                        "isHidden"])
        }
        let system = try #require(json["systemVolume"] as? [String: Any])
        #expect(Set(system.keys) == ["deviceUID", "deviceName", "volume", "muted"])

        let device = try #require((json["devices"] as? [[String: Any]])?.first)
        #expect(Set(device.keys) == ["uid", "name", "systemName", "transport", "isDefault", "volume", "muted",
                                     "isHidden"])
        let rule = try #require((json["rules"] as? [[String: Any]])?.first)
        #expect(Set(rule.keys) == ["bundleId", "appName", "deviceUID", "followsSystemDefault", "deviceName", "volume",
                                   "muted", "status", "destinations"])  // no "error" unless failed
        let destination = try #require((rule["destinations"] as? [[String: Any]])?.first)
        #expect(Set(destination.keys) == ["deviceUID", "followsSystemDefault", "deviceName", "volume", "muted", "status"])
    }

    // MARK: Destinations (phase 11)

    /// The path for one destination, the device percent-encoded like JavaScript's `encodeURIComponent`.
    private func destinationPath(_ bundleID: String, _ device: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        return "/v1/rules/\(bundleID)/destinations/" + device.addingPercentEncoding(withAllowedCharacters: unreserved)!
    }

    /// The main destination's device is unplugged ("Elsewhere"); adding the speakers plays the app there at once,
    /// and the state lists both, each with its own status.
    @Test func putDestinationAddsADeviceAndStateListsEveryDestination() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "Elsewhere", volume: 0.3))

        let response = try call("PUT", destinationPath("com.example.app", speakers.uid), body: #"{"volume":0.6}"#)
        #expect(response.status == .ok)
        let rule = try decode(API.Rule.self, response)
        #expect(rule.status == "waiting-for-app")  // plays on the speakers, though the main device is missing
        #expect(rule.deviceUID == "Elsewhere")     // the flat fields stay the main destination's
        #expect(rule.volume == 0.3)
        #expect(rule.destinations == [
            API.Destination(deviceUID: "Elsewhere", followsSystemDefault: false, deviceName: nil, volume: 0.3,
                            muted: false, status: "device-missing", error: nil),
            API.Destination(deviceUID: speakers.uid, followsSystemDefault: false, deviceName: speakers.name, volume: 0.6,
                            muted: false, status: "waiting-for-app", error: nil),
        ])
        #expect(backend.running.map(\.outputUID) == [speakers.uid])
        #expect(backend.running.first?.volume == 0.6)

        let state = try decode(API.State.self, try call("GET", "/v1/state"))
        #expect(state.rules.first?.destinations == rule.destinations)
    }

    /// An existing destination's level changes without a device check (it may be unplugged), without restarting,
    /// and without touching the others. UIDs with spaces and commas work when percent-encoded.
    @Test func putDestinationChangesOnlyThatDestinationsLevel() throws {
        let odd = "AppleUSBAudioEngine:Apple, Inc.:EarPods:1"
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid, volume: 0.8,
                                    extraDestinations: [.init(output: .device(uid: odd), volume: 0.5)]))

        #expect(try call("PUT", destinationPath("com.example.app", odd), body: #"{"muted":true}"#).status == .ok)
        #expect(try call("PUT", destinationPath("com.example.app", speakers.uid), body: #"{"volume":0.4}"#).status == .ok)

        let rule = try #require(model.store.rules["com.example.app"])
        #expect(rule.destinations == [.init(output: .device(uid: speakers.uid), volume: 0.4),
                                      .init(output: .device(uid: odd), volume: 0.5, muted: true)])
        #expect(backend.started.count == 1)  // the speakers' route faded, nothing restarted
        #expect(backend.running.first?.volumeHistory == [0.8, 0.4])
    }

    /// "default" is the system default; an empty body adds it at full volume. Here the default *is* the main
    /// destination's device, so it doesn't play twice.
    @Test func putDestinationDefaultWithAnEmptyBody() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid))
        let rule = try decode(API.Rule.self, try call("PUT", destinationPath("com.example.app", "default")))
        #expect(rule.destinations.map(\.followsSystemDefault) == [false, true])
        #expect(rule.destinations.last?.volume == 1)
        #expect(rule.destinations.last?.status == "same-device")
        #expect(backend.running.count == 1)
    }

    @Test func putDestinationErrors() throws {
        #expect(errorCode(try call("PUT", destinationPath("com.example.app", speakers.uid), body: "{}")) == "rule_not_found")

        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid))
        let unknown = try call("PUT", destinationPath("com.example.app", "NoSuchDevice"), body: "{}")
        #expect(unknown.status == .badRequest)
        #expect(errorCode(unknown) == "device_not_found")
        #expect(errorCode(try call("PUT", destinationPath("com.example.app", speakers.uid), body: #"{"volume":2}"#)) == "invalid_volume")
        #expect(errorCode(try call("PUT", destinationPath("com.example.app", speakers.uid), body: "nope")) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/bad%20id/destinations/x", body: "{}")) == "invalid_bundle_id")
        #expect(try call("POST", destinationPath("com.example.app", speakers.uid), body: "{}").status == .methodNotAllowed)
        #expect(model.store.rules["com.example.app"]?.destinations.count == 1)
    }

    /// Removing one destination stops only its route; removing the last removes the rule; removing what isn't there
    /// is a no-op. Always 204.
    @Test func deleteDestination() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "Elsewhere",
                                    extraDestinations: [.init(output: .device(uid: speakers.uid))]))
        model.reconcileNow()
        #expect(backend.running.count == 1)

        #expect(try call("DELETE", destinationPath("com.example.app", "NotThere")).status == .noContent)
        #expect(model.store.rules["com.example.app"]?.destinations.count == 2)

        // The main one goes: the speakers become main, and their route keeps playing.
        #expect(try call("DELETE", destinationPath("com.example.app", "Elsewhere")).status == .noContent)
        #expect(model.store.rules["com.example.app"]?.output == .device(uid: speakers.uid))
        #expect(backend.started.count == 1)
        #expect(backend.running.count == 1)

        #expect(try call("DELETE", destinationPath("com.example.app", speakers.uid)).status == .noContent)
        #expect(model.store.rules.isEmpty)
        #expect(backend.running.isEmpty)
        #expect(try call("DELETE", destinationPath("com.example.app", speakers.uid)).status == .noContent)
    }

    // MARK: PUT /v1/rules/{bundleId}/output

    private func putAppOutput(_ body: String, bundleID: String = "com.example.app") throws -> HTTPResponse {
        try call("PUT", "/v1/rules/\(bundleID)/output", body: body)
    }

    /// Two devices, routed to a third: only there, at the main one's level. Helpers and the name stay.
    @Test func outputMovesTheAppFromAllItsDevices() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "A", appName: "Example",
                                    helperBundleIDs: ["com.example.app.helper"], volume: 0.3, muted: true,
                                    extraDestinations: [.init(output: .device(uid: "B"), volume: 0.6)]))
        let rule = try decode(API.Rule.self, putAppOutput(#"{"device":"\#(speakers.uid)"}"#, bundleID: "COM.example.app"))
        #expect(rule.destinations.map(\.deviceUID) == [speakers.uid])
        #expect(rule.status == "waiting-for-app")  // reconciled already
        #expect(model.store.rules.count == 1)
        let saved = try #require(RulesStore(fileURL: model.store.fileURL).rules["com.example.app"])
        #expect(saved.destinations == [.init(output: .device(uid: speakers.uid), volume: 0.3, muted: true)])
        #expect(saved.helperBundleIDs == ["com.example.app.helper"])
        #expect(saved.appName == "Example")
        #expect(backend.running.map(\.outputUID) == [speakers.uid])
    }

    /// One it already plays on keeps its own level, and its route keeps running.
    @Test func outputOnOneOfItsDevicesDropsTheOthers() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "A", volume: 0.3,
                                    extraDestinations: [.init(output: .device(uid: speakers.uid), volume: 0.6)]))
        model.reconcileNow()
        _ = try putAppOutput(#"{"device":"\#(speakers.uid)"}"#)
        #expect(model.store.rules["com.example.app"]?.destinations == [.init(output: .device(uid: speakers.uid), volume: 0.6)])
        #expect(backend.started.count == 1)
    }

    @Test func outputWithAddKeepsTheOthers() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "A", volume: 0.3))
        let body = #"{"device":"\#(speakers.uid)","add":true}"#
        for _ in 1...2 {  // adding it again changes nothing
            let rule = try decode(API.Rule.self, putAppOutput(body))
            #expect(rule.destinations.map(\.deviceUID) == ["A", speakers.uid])
            #expect(rule.destinations.map(\.volume) == [0.3, 1])
        }
    }

    @Test func outputMakesARuleForANewApp() throws {
        let rule = try decode(API.Rule.self, putAppOutput(#"{"device":"default"}"#))
        #expect(rule.followsSystemDefault)
        #expect(rule.volume == 1)
        #expect(!rule.muted)
    }

    @Test func outputErrors() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "A"))
        #expect(errorCode(try putAppOutput("{}")) == "invalid_body")
        #expect(errorCode(try putAppOutput(#"{"device":""}"#)) == "invalid_device")
        #expect(errorCode(try putAppOutput(#"{"device":"default"}"#, bundleID: "bad%20id")) == "invalid_bundle_id")
        let unplugged = try putAppOutput(#"{"device":"Unplugged"}"#)
        #expect(unplugged.status == .badRequest)
        #expect(errorCode(unplugged) == "device_not_found")
        #expect(model.store.rules["com.example.app"]?.output == .device(uid: "A"))
    }

    // MARK: PUT /v1/rules/{bundleId}/volume

    private func putAppVolume(_ body: String, bundleID: String = "com.example.app") throws -> HTTPResponse {
        try call("PUT", "/v1/rules/\(bundleID)/volume", body: body)
    }

    @Test func volumeAlsoUnmutesTheApp() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid, volume: 0.3, muted: true))
        let rule = try decode(API.Rule.self, putAppVolume(#"{"volume":0.5}"#, bundleID: "COM.example.app"))
        #expect(rule.bundleId == "com.example.app")
        #expect(rule.volume == 0.5)
        #expect(!rule.muted)
        #expect(backend.running.first?.volume == 0.5)  // reconciled already
        #expect(RulesStore(fileURL: model.store.fileURL).rules["com.example.app"]?.volume == 0.5)
    }

    /// A split like 80/40 was chosen on purpose: the request has to say which device, or all.
    @Test func volumeOnSeveralDevicesNeedsToKnowWhich() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid, volume: 0.8, muted: true,
                                    extraDestinations: [.init(output: .systemDefault, volume: 0.4, muted: true)]))
        let refused = try putAppVolume(#"{"volume":0.5}"#)
        #expect(refused.status == .conflict)
        #expect(errorCode(refused) == "several_devices")
        #expect(model.store.rules["com.example.app"]?.destinations.map(\.volume) == [0.8, 0.4])

        // One: the other keeps its volume and its mute.
        let one = try decode(API.Rule.self, putAppVolume(#"{"volume":0.5,"device":"default"}"#))
        #expect(one.destinations.map(\.volume) == [0.8, 0.5])
        #expect(one.destinations.map(\.muted) == [true, false])

        let every = try decode(API.Rule.self, putAppVolume(#"{"volume":0.6,"allDevices":true}"#))
        #expect(every.destinations.map(\.volume) == [0.6, 0.6])
        #expect(every.destinations.map(\.muted) == [false, false])
    }

    @Test func volumeCreatesARuleOnlyWhenAsked() throws {
        #expect(errorCode(try putAppVolume(#"{"volume":0.5}"#)) == "rule_not_found")
        #expect(errorCode(try putAppVolume(#"{"volume":0.5,"device":"x","createRule":true}"#)) == "rule_not_found")
        #expect(model.store.rules.isEmpty)

        let rule = try decode(API.Rule.self, putAppVolume(#"{"volume":0.5,"createRule":true}"#))
        #expect(rule.followsSystemDefault)
        #expect(rule.volume == 0.5)
        #expect(!rule.muted)
    }

    @Test func appVolumeErrors() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid))
        #expect(errorCode(try putAppVolume("{}")) == "invalid_body")
        #expect(errorCode(try putAppVolume(#"{"volume":1.5}"#)) == "invalid_volume")
        #expect(errorCode(try putAppVolume(#"{"volume":0.5,"device":"x","allDevices":true}"#)) == "invalid_body")
        #expect(errorCode(try putAppVolume(#"{"volume":0.5,"device":""}"#)) == "invalid_device")
        #expect(errorCode(try putAppVolume(#"{"volume":0.5}"#, bundleID: "bad%20id")) == "invalid_bundle_id")
        let elsewhere = try putAppVolume(#"{"volume":0.5,"device":"Elsewhere"}"#)
        #expect(elsewhere.status == .notFound)
        #expect(errorCode(elsewhere) == "destination_not_found")
        #expect(model.store.rules["com.example.app"]?.volume == 1)
    }

    // MARK: PUT /v1/rules/{bundleId}/mute

    @Test func muteSilencesEveryDeviceAndKeepsTheVolumes() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: speakers.uid, volume: 0.3,
                                    extraDestinations: [.init(output: .device(uid: "Elsewhere"), volume: 0.6)]))

        // Any spelling of the bundle ID, like the other rule routes.
        let muted = try decode(API.Rule.self, call("PUT", "/v1/rules/COM.example.app/mute", body: #"{"muted":true}"#))
        #expect(muted.bundleId == "com.example.app")
        #expect(muted.muted)
        #expect(muted.destinations.map(\.muted) == [true, true])
        #expect(muted.destinations.map(\.volume) == [0.3, 0.6])
        #expect(backend.running.first?.volume == 0)  // reconciled already
        #expect(RulesStore(fileURL: model.store.fileURL).rules["com.example.app"]?.destinations.map(\.muted) == [true, true])

        let unmuted = try decode(API.Rule.self, call("PUT", "/v1/rules/com.example.app/mute", body: #"{"muted":false}"#))
        #expect(unmuted.destinations.map(\.muted) == [false, false])
        #expect(unmuted.destinations.map(\.volume) == [0.3, 0.6])
    }

    @Test func muteCreatesARuleOnlyWhenAsked() throws {
        let path = "/v1/rules/com.example.new/mute"
        for body in [#"{"muted":true}"#, #"{"muted":true,"createRule":false}"#] {
            let refused = try call("PUT", path, body: body)
            #expect(refused.status == .notFound)
            #expect(errorCode(refused) == "rule_not_found")
        }
        #expect(model.store.rules.isEmpty)

        let rule = try decode(API.Rule.self, call("PUT", path, body: #"{"muted":true,"createRule":true}"#))
        #expect(rule.followsSystemDefault)
        #expect(rule.muted)
        #expect(rule.volume == 1)
        #expect(model.store.rules.count == 1)
    }

    @Test func muteErrors() throws {
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app/mute", body: "{}")) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/bad%20id/mute", body: #"{"muted":true}"#)) == "invalid_bundle_id")
        #expect(try call("DELETE", "/v1/rules/com.example.app/mute").status == .methodNotAllowed)
    }

    // MARK: PUT

    @Test func putCreatesARuleAndAnswersWithItsFreshStatus() throws {
        let response = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        #expect(response.status == .ok)
        let rule = try decode(API.Rule.self, response)
        #expect(rule == API.Rule(bundleId: "com.example.app", appName: "Example", deviceUID: speakers.uid,
                                 followsSystemDefault: false, deviceName: speakers.name, volume: 1, muted: false,
                                 status: "waiting-for-app", error: nil, destinations: [
                                    API.Destination(deviceUID: speakers.uid, followsSystemDefault: false,
                                                    deviceName: speakers.name, volume: 1, muted: false,
                                                    status: "waiting-for-app", error: nil),
                                 ]))
        #expect(backend.running.map(\.target) == [.bundleIDs(["com.example.app"])])
        #expect(model.store.rules["com.example.app"]?.appName == "Example")
    }

    @Test func putKeepsLearnedHelpersAndTheExistingSpelling() throws {
        try model.store.upsert(Rule(bundleID: "com.google.Chrome", deviceUID: speakers.uid, appName: "Google Chrome",
                                    helperBundleIDs: ["com.google.Chrome.helper"]))
        // Different capitalisation, no appName: still the same rule.
        let response = try call("PUT", "/v1/rules/COM.GOOGLE.CHROME", body: putBody(speakers.uid))
        #expect(response.status == .ok)
        #expect(model.store.rules.count == 1)
        let rule = try #require(model.store.rules["com.google.Chrome"])
        #expect(rule.helperBundleIDs == ["com.google.Chrome.helper"])
        #expect(rule.appName == "Google Chrome")
    }

    /// PUT sets the main destination only: extra destinations (phase 11) survive every change made by today's clients.
    /// Moving the main destination onto an extra's device merges the two.
    @Test func putKeepsExtraDestinations() throws {
        // PUT only accepts connected devices, and the tests can only count on the default output being one.
        let extras: [Rule.Destination] = [.init(output: .device(uid: speakers.uid), volume: 0.5), .init(output: .device(uid: "BT"))]
        try model.store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "Elsewhere", extraDestinations: extras))

        #expect(try call("PUT", "/v1/rules/com.apple.Music", body: #"{"volume":0.2}"#).status == .ok)
        #expect(model.store.rules["com.apple.Music"]?.extraDestinations.elementsEqual(extras) == true)

        #expect(try call("PUT", "/v1/rules/com.apple.Music", body: putBody(speakers.uid)).status == .ok)
        let rule = try #require(model.store.rules["com.apple.Music"])
        #expect(rule.destinations == [.init(output: .device(uid: speakers.uid), volume: 0.2), .init(output: .device(uid: "BT"))])
    }

    @Test func putWithoutVolumeKeepsIt() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "Elsewhere", volume: 0.3))
        let rule = try decode(API.Rule.self, try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid)))
        #expect(rule.volume == 0.3)
        #expect(rule.deviceUID == speakers.uid)
        #expect(backend.running.map(\.volume) == [0.3])
    }

    /// The Raycast volume actions send only `volume`: the route keeps running and fades, nothing restarts.
    @Test func putVolumeOnlyChangesTheVolumeWithoutRestarting() throws {
        _ = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        let response = try call("PUT", "/v1/rules/COM.EXAMPLE.APP", body: #"{"volume":0.4}"#)
        #expect(response.status == .ok)
        let rule = try decode(API.Rule.self, response)
        #expect(rule.volume == 0.4)
        #expect(rule.deviceUID == speakers.uid)
        #expect(rule.appName == "Example")
        #expect(model.store.rules["com.example.app"]?.volume == 0.4)
        #expect(backend.started.count == 1)
        #expect(backend.started.first?.volumeHistory == [1, 0.4])
    }

    @Test func putVolumeOnlyWorksWhileTheDeviceIsUnplugged() throws {
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "Unplugged"))
        let response = try call("PUT", "/v1/rules/com.example.app", body: #"{"volume":0}"#)
        #expect(response.status == .ok)
        let rule = try decode(API.Rule.self, response)
        #expect(rule.volume == 0)
        #expect(rule.status == "device-missing")
        #expect(rule.deviceName == nil)  // never seen: no name known (Raycast shows "Disconnected device")
    }

    /// An unplugged device is named by the name settings.json remembers, in the rule and its destinations, so Raycast
    /// can say which device is missing; the user's own name wins. The panel names it the same way.
    @Test func unpluggedDeviceIsNamedByItsRememberedName() throws {
        try model.store.rememberNames([(deviceUID: "Unplugged", deviceName: "EarPods")])
        try model.store.upsert(Rule(bundleID: "com.example.app", deviceUID: "Unplugged"))
        model.reconcileNow()
        let rule = try decode(API.State.self, try call("GET", "/v1/state")).rules.first
        #expect(rule?.status == "device-missing")
        #expect(rule?.deviceName == "EarPods")
        #expect(rule?.destinations.first?.deviceName == "EarPods")
        #expect(model.displayName(of: .device(uid: "Unplugged")) == "EarPods (not connected)")

        try model.store.setName("Desk", deviceUID: "Unplugged", deviceName: nil)
        #expect(try decode(API.State.self, try call("GET", "/v1/state")).rules.first?.deviceName == "Desk")
        #expect(model.displayName(of: .device(uid: "Unplugged")) == "Desk (not connected)")
    }

    /// Mute and volume are independent: each PUT changes only what it names, and the route never restarts.
    @Test func muteKeepsTheVolumeAndTheyChangeIndependently() throws {
        _ = try call("PUT", "/v1/rules/com.example.app", body: #"{"deviceUID":"\#(speakers.uid)","volume":0.4}"#)

        let muted = try decode(API.Rule.self, try call("PUT", "/v1/rules/com.example.app", body: #"{"muted":true}"#))
        #expect(muted.muted)
        #expect(muted.volume == 0.4)

        let louder = try decode(API.Rule.self, try call("PUT", "/v1/rules/com.example.app", body: #"{"volume":0.6}"#))
        #expect(louder.muted)                           // still muted: the API doesn't couple them
        #expect(louder.volume == 0.6)

        let unmuted = try decode(API.Rule.self, try call("PUT", "/v1/rules/com.example.app", body: #"{"muted":false}"#))
        #expect(!unmuted.muted)

        #expect(backend.started.count == 1)
        #expect(backend.started.first?.volumeHistory == [0.4, 0, 0.6])   // silent while muted, then the new level
        #expect(model.store.rules["com.example.app"]?.muted == false)
    }

    /// `speakers` is the default output in these tests, so a default-following rule routes there.
    @Test func putCanFollowTheSystemDefault() throws {
        let response = try call("PUT", "/v1/rules/com.example.app", body: #"{"followsSystemDefault":true,"volume":0.4}"#)
        #expect(response.status == .ok)
        let rule = try decode(API.Rule.self, response)
        #expect(rule.followsSystemDefault)
        #expect(rule.deviceUID == nil)
        #expect(rule.deviceName == speakers.name)      // where it plays right now
        #expect(rule.volume == 0.4)
        #expect(model.store.rules["com.example.app"]?.output == .systemDefault)
        #expect(backend.running.map(\.outputUID) == [speakers.uid])

        let json = try #require(try JSONSerialization.jsonObject(with: response.body) as? [String: Any])
        #expect(!json.keys.contains("deviceUID"))               // left out, not null
    }

    @Test func putSwitchesBetweenADeviceAndTheDefault() throws {
        _ = try call("PUT", "/v1/rules/com.example.app", body: #"{"followsSystemDefault":true,"volume":0.4}"#)
        _ = try call("PUT", "/v1/rules/com.example.app", body: #"{"volume":0.5}"#)
        #expect(model.store.rules["com.example.app"]?.output == .systemDefault)    // volume alone keeps following

        let fixed = try decode(API.Rule.self, try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid)))
        #expect(!fixed.followsSystemDefault)
        #expect(fixed.deviceUID == speakers.uid)
        #expect(fixed.volume == 0.5)

        let back = try decode(API.Rule.self, try call("PUT", "/v1/rules/com.example.app", body: #"{"followsSystemDefault":true}"#))
        #expect(back.followsSystemDefault)
    }

    @Test func putErrors() throws {
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: putBody("NoSuchDevice"))) == "device_not_found")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: "not json")) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"appName":"x"}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app")) == "invalid_body")              // no body
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: putBody(""))) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/bad%20id", body: putBody(speakers.uid))) == "invalid_bundle_id")
        // An output is either a device or the default, never both or neither.
        let both = #"{"deviceUID":"\#(speakers.uid)","followsSystemDefault":true}"#
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: both)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"followsSystemDefault":false}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"muted":true}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"deviceUID":"\#(speakers.uid)","muted":"yes"}"#)) == "invalid_body")
        // A new rule needs an output; volume alone isn't enough.
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"volume":0.5}"#)) == "invalid_body")
        // Volume: out of range is refused, not clamped; a wrong type is a bad body.
        let ok = speakers.uid
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"deviceUID":"\#(ok)","volume":1.5}"#)) == "invalid_volume")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"deviceUID":"\#(ok)","volume":-0.1}"#)) == "invalid_volume")
        #expect(errorCode(try call("PUT", "/v1/rules/com.example.app", body: #"{"deviceUID":"\#(ok)","volume":"loud"}"#)) == "invalid_body")
        #expect(model.store.rules.isEmpty)
        #expect(backend.started.isEmpty)
    }

    // MARK: System volume

    @Test func stateIncludesTheSystemVolume() throws {
        let state = try decode(API.State.self, try call("GET", "/v1/state"))
        #expect(state.systemVolume == API.SystemVolume(deviceUID: "FakeSpeakers", deviceName: "Fake Speakers",
                                                       volume: 0.5, muted: false))
        systemVolume.current = nil
        #expect(try decode(API.State.self, try call("GET", "/v1/state")).systemVolume == nil)
    }

    @Test func putSystemVolumeSetsOnlyWhatItIsGiven() throws {
        let quieter = try decode(API.SystemVolume.self, try call("PUT", "/v1/system-volume", body: #"{"volume":0.3}"#))
        #expect(quieter.volume == 0.3)
        #expect(quieter.muted == false)

        let muted = try decode(API.SystemVolume.self, try call("PUT", "/v1/system-volume", body: #"{"muted":true}"#))
        #expect(muted.muted == true)
        #expect(muted.volume == 0.3)                    // independent, as on rules
        #expect(systemVolume.current?.volume == 0.3)
        #expect(backend.started.isEmpty)                // nothing to do with routing
    }

    @Test func putSystemVolumeErrors() throws {
        #expect(errorCode(try call("PUT", "/v1/system-volume", body: #"{"volume":1.5}"#)) == "invalid_volume")
        #expect(errorCode(try call("PUT", "/v1/system-volume", body: #"{"volume":"loud"}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/system-volume", body: "nope")) == "invalid_body")
        #expect(try call("GET", "/v1/system-volume").status == .methodNotAllowed)

        systemVolume.current?.volume = nil              // e.g. an HDMI display
        #expect(errorCode(try call("PUT", "/v1/system-volume", body: #"{"volume":0.5}"#)) == "volume_unsupported")
        systemVolume.current = nil
        #expect(errorCode(try call("PUT", "/v1/system-volume", body: #"{"muted":true}"#)) == "no_default_output")
    }

    // MARK: Settings

    @Test func settingsStartOnAndPutChangesOnlyWhatsGiven() throws {
        #expect(try decode(API.State.self, try call("GET", "/v1/state")).settings
                == API.Settings(showVolumeHUD: true, volumeHUDPosition: .topRight))

        let off = try decode(API.Settings.self, try call("PUT", "/v1/settings", body: #"{"showVolumeHUD":false}"#))
        #expect(off == API.Settings(showVolumeHUD: false, volumeHUDPosition: .topRight))
        #expect(model.store.settings.showVolumeHUD == false)
        #expect(try decode(API.State.self, try call("GET", "/v1/state")).settings.showVolumeHUD == false)

        let unchanged = try decode(API.Settings.self, try call("PUT", "/v1/settings", body: "{}"))
        #expect(unchanged == API.Settings(showVolumeHUD: false, volumeHUDPosition: .topRight))

        let left = try decode(API.Settings.self, try call("PUT", "/v1/settings", body: #"{"volumeHUDPosition":"topLeft"}"#))
        #expect(left == API.Settings(showVolumeHUD: false, volumeHUDPosition: .topLeft))
        #expect(model.store.settings.volumeHUDPosition == .topLeft)
        #expect(try decode(API.State.self, try call("GET", "/v1/state")).settings.volumeHUDPosition == .topLeft)
    }

    @Test func settingsErrors() throws {
        #expect(errorCode(try call("PUT", "/v1/settings", body: #"{"showVolumeHUD":"no"}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/settings", body: #"{"volumeHUDPosition":"bottomLeft"}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/settings", body: "nope")) == "invalid_body")
        #expect(try call("GET", "/v1/settings").status == .methodNotAllowed)
    }

    @Test func mcpFlagsStartOffAndPutMergesEachField() throws {
        #expect(try decode(API.State.self, try call("GET", "/v1/state")).settings.mcp == MCPSettings())

        let enabled = try decode(API.Settings.self,
                                 try call("PUT", "/v1/settings", body: #"{"mcp":{"enabled":true}}"#))
        #expect(enabled.mcp == MCPSettings(enabled: true))
        #expect(model.store.settings.mcp == MCPSettings(enabled: true))

        let withObserve = try decode(API.Settings.self,
                                     try call("PUT", "/v1/settings", body: #"{"mcp":{"observe":true}}"#))
        #expect(withObserve.mcp == MCPSettings(enabled: true, observe: true))

        let allOn = try decode(API.Settings.self,
                               try call("PUT", "/v1/settings",
                                        body: #"{"mcp":{"adjust":true,"route":true}}"#))
        #expect(allOn.mcp == MCPSettings(enabled: true, observe: true, adjust: true, route: true))

        let keptHUD = try decode(API.Settings.self, try call("PUT", "/v1/settings", body: #"{"mcp":{"enabled":false}}"#))
        #expect(keptHUD.showVolumeHUD == true)  // Volume HUD field untouched by MCP patches
        #expect(keptHUD.mcp.enabled == false && keptHUD.mcp.observe == true)
    }

    @Test func mcpFlagsInvalidBody() throws {
        #expect(errorCode(try call("PUT", "/v1/settings", body: #"{"mcp":{"enabled":"yes"}}"#)) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/settings", body: #"{"mcp":"off"}"#)) == "invalid_body")
    }

    // MARK: Hidden devices

    private func hiddenPath(_ uid: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        return "/v1/hidden-devices/" + uid.addingPercentEncoding(withAllowedCharacters: unreserved)!
    }

    /// Hiding a connected device remembers its name, marks it in `devices`, and lists it; showing it undoes both.
    @Test func hideAndShowADevice() throws {
        let hidden = try decode(API.HiddenDevice.self, try call("PUT", hiddenPath(speakers.uid)))
        #expect(hidden == API.HiddenDevice(deviceUID: speakers.uid, deviceName: speakers.name, isConnected: true))
        #expect(model.store.hiddenDevices == [HiddenDevice(deviceUID: speakers.uid, deviceName: speakers.name)])

        var state = try decode(API.State.self, try call("GET", "/v1/state"))
        #expect(state.hiddenDevices == [hidden])
        #expect(state.devices.first { $0.uid == speakers.uid }?.isHidden == true)
        #expect(state.devices.filter { $0.uid != speakers.uid }.allSatisfy { !$0.isHidden })
        _ = try call("PUT", hiddenPath(speakers.uid))  // again: still one entry
        #expect(model.store.hiddenDevices.count == 1)

        let shown = try call("DELETE", hiddenPath(speakers.uid))
        #expect(shown.status == .noContent)
        state = try decode(API.State.self, try call("GET", "/v1/state"))
        #expect(state.hiddenDevices.isEmpty)
        #expect(state.devices.allSatisfy { !$0.isHidden })
        #expect(try call("DELETE", hiddenPath(speakers.uid)).status == .noContent)  // not hidden: still 204
    }

    /// An unplugged device can be hidden too (no name known); one hidden while connected keeps its name when it goes.
    @Test func hiddenDevicesThatArentConnected() throws {
        let uid = "Unplugged:Monitor, Inc.:1"  // made up: the tests see the Mac's real devices
        let response = try decode(API.HiddenDevice.self, try call("PUT", hiddenPath(uid)))
        #expect(response == API.HiddenDevice(deviceUID: uid, deviceName: nil, isConnected: false))

        try model.store.hide(HiddenDevice(deviceUID: "Gone", deviceName: "Old TV"))
        let state = try decode(API.State.self, try call("GET", "/v1/state"))
        #expect(state.hiddenDevices.last == API.HiddenDevice(deviceUID: "Gone", deviceName: "Old TV", isConnected: false))
    }

    @Test func hiddenDeviceErrors() throws {
        #expect(try call("GET", hiddenPath(speakers.uid)).status == .methodNotAllowed)
        #expect(errorCode(try call("PUT", "/v1/hidden-devices/")) != nil)  // no UID: refused, whatever the code
    }

    // MARK: PUT /v1/devices/{deviceUID}/volume

    /// The path for a device's volume, the UID percent-encoded like JavaScript's `encodeURIComponent`.
    private func deviceVolumePath(_ uid: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        return "/v1/devices/" + uid.addingPercentEncoding(withAllowedCharacters: unreserved)! + "/volume"
    }

    /// Goes to the device's own watcher (not the system volume), and the answer and the state show the new level.
    @Test func putDeviceVolumeSetsThatDevicesOwnLevel() throws {
        let path = deviceVolumePath(speakers.uid)
        let quieter = try decode(API.Device.self, try call("PUT", path, body: #"{"volume":0.3}"#))
        #expect(quieter.uid == speakers.uid)
        #expect(quieter.volume == 0.3)
        #expect(quieter.muted == false)
        let muted = try decode(API.Device.self, try call("PUT", path, body: #"{"muted":true}"#))
        #expect(muted.volume == 0.3)  // mute leaves the level alone
        #expect(muted.muted == true)

        let watcher = try #require(model.deviceVolumes[speakers.uid] as? FakeDeviceVolume)
        #expect(watcher.log == ["volume 0.3", "mute"])
        #expect(systemVolume.log.isEmpty)
        let listed = try decode(API.State.self, try call("GET", "/v1/state")).devices.first { $0.uid == speakers.uid }
        #expect(listed?.volume == 0.3)
        #expect(listed?.muted == true)
    }

    /// `unmute`: only a muted device is unmuted, one that can't mute doesn't refuse it, and `muted` wins. Without it a
    /// volume leaves the mute alone, as clients from before it expect.
    @Test func anOutputVolumeUnmutesWhenAsked() throws {
        let watcher = try #require(model.deviceVolumes[speakers.uid] as? FakeDeviceVolume)
        for (path, device) in [(deviceVolumePath(speakers.uid), watcher), ("/v1/system-volume", systemVolume)] {
            device.current?.muted = true
            _ = try call("PUT", path, body: #"{"volume":0.3}"#)
            #expect(device.current?.muted == true)
            _ = try call("PUT", path, body: #"{"volume":0.4,"muted":true,"unmute":true}"#)
            #expect(device.current?.muted == true)
            _ = try call("PUT", path, body: #"{"volume":0.5,"unmute":true}"#)
            #expect(device.current?.muted == false)
            #expect(device.current?.volume == 0.5)

            device.current?.muted = nil  // e.g. an HDMI display
            #expect(try call("PUT", path, body: #"{"volume":0.6,"unmute":true}"#).status == .ok)
            #expect(device.log == ["volume 0.3", "volume 0.4", "mute", "volume 0.5", "unmute", "volume 0.6"])
        }
    }

    @Test func putDeviceVolumeErrors() throws {
        let path = deviceVolumePath(speakers.uid)
        #expect(errorCode(try call("PUT", path, body: #"{"volume":-0.1}"#)) == "invalid_volume")
        #expect(errorCode(try call("PUT", path, body: "nope")) == "invalid_body")
        #expect(try call("GET", path).status == .methodNotAllowed)

        let missing = try call("PUT", deviceVolumePath("Unplugged:Device, Inc.:1"), body: #"{"volume":0.5}"#)
        #expect(missing.status == .notFound)
        #expect(errorCode(missing) == "device_not_found")

        let watcher = try #require(model.deviceVolumes[speakers.uid] as? FakeDeviceVolume)
        watcher.current?.volume = nil  // e.g. an HDMI display
        #expect(errorCode(try call("PUT", path, body: #"{"volume":0.5}"#)) == "volume_unsupported")
        #expect(watcher.log.isEmpty)  // nothing was set, a bad body included
    }

    // MARK: PUT / DELETE /v1/devices/{deviceUID}/name

    private func deviceNamePath(_ uid: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        return "/v1/devices/" + uid.addingPercentEncoding(withAllowedCharacters: unreserved)! + "/name"
    }

    /// PUT answers with the renamed device; DELETE (or a blank name) gives macOS's back. Both saved.
    @Test func putAndDeleteDeviceName() throws {
        let path = deviceNamePath(speakers.uid)
        let renamed = try decode(API.Device.self, try call("PUT", path, body: #"{"name":"  Desk  "}"#))
        #expect(renamed.name == "Desk")
        #expect(renamed.systemName == speakers.systemName)
        #expect(model.store.customName(forDeviceUID: speakers.uid) == "Desk")
        #expect(try decode(API.State.self, call("GET", "/v1/state")).devices.first { $0.uid == speakers.uid }?.name == "Desk")

        #expect(try call("DELETE", path).status == .noContent)
        #expect(model.store.customName(forDeviceUID: speakers.uid) == nil)
        #expect(try call("DELETE", path).status == .noContent)  // not renamed: still fine

        _ = try call("PUT", path, body: #"{"name":"Desk"}"#)
        let blank = try decode(API.Device.self, try call("PUT", path, body: #"{"name":" "}"#))
        #expect(blank.name == speakers.systemName)
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: speakers.uid, deviceName: speakers.systemName)])
    }

    @Test func putDeviceNameErrors() throws {
        let path = deviceNamePath(speakers.uid)
        #expect(errorCode(try call("PUT", path, body: "nope")) == "invalid_body")
        #expect(errorCode(try call("PUT", path, body: #"{"name":null}"#)) == "invalid_body")
        let long = String(repeating: "x", count: APIServer.maxDeviceNameLength + 1)
        #expect(errorCode(try call("PUT", path, body: #"{"name":"\#(long)"}"#)) == "invalid_name")
        #expect(try call("GET", path).status == .methodNotAllowed)

        let missing = try call("PUT", deviceNamePath("Unplugged:Device, Inc.:1"), body: #"{"name":"Desk"}"#)
        #expect(missing.status == .notFound)
        #expect(errorCode(missing) == "device_not_found")
        #expect(model.store.deviceSettings.isEmpty)  // nothing was saved
    }

    // MARK: Inputs (phase 12)

    /// A connected input (the default one) and its fake watcher. nil on a Mac without any input.
    private func mic() throws -> (uid: String, watcher: FakeDeviceVolume)? {
        guard let uid = model.devices.defaultInputUID ?? model.devices.systemInputDevices.first?.uid else { return nil }
        return (uid, try #require(model.inputVolumes[uid] as? FakeDeviceVolume))
    }

    private func inputVolumePath(_ uid: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        return "/v1/input-devices/" + uid.addingPercentEncoding(withAllowedCharacters: unreserved)! + "/volume"
    }

    /// Every connected input is listed with its gain and mute; only the default input is marked default.
    @Test func stateListsTheInputs() throws {
        let state = try decode(API.State.self, call("GET", "/v1/state"))
        #expect(Set(state.inputDevices.map(\.uid)) == Set(model.devices.systemInputDevices.map(\.uid)))
        #expect(state.inputDevices.filter(\.isDefault).map(\.uid) == model.devices.defaultInputUID.map { [$0] } ?? [])
        #expect(state.inputDevices.allSatisfy { $0.volume == 0.5 && $0.muted == false && !$0.isHidden })
        #expect(state.hiddenInputs.isEmpty)
    }

    /// The writer gets the device (a recorder here); the answer is the device as listed.
    @Test func putDefaultOutputWritesItAndAnswersWithTheDevice() throws {
        let device = try decode(API.Device.self,
                                try call("PUT", "/v1/default-output", body: #"{"deviceUID":"\#(speakers.uid)"}"#))
        #expect(device.uid == speakers.uid)
        #expect(outputWrites.ids == [try #require(try AudioObjectID.deviceID(forUID: speakers.uid))])
        #expect(inputWrites.ids.isEmpty)
    }

    @Test func putDefaultOutputErrors() throws {
        #expect(errorCode(try call("PUT", "/v1/default-output", body: "nope")) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/default-output", body: #"{"deviceUID":""}"#)) == "invalid_body")
        let unknown = try call("PUT", "/v1/default-output", body: #"{"deviceUID":"Unplugged:1"}"#)
        #expect(unknown.status == .badRequest)
        #expect(errorCode(unknown) == "device_not_found")
        if let inputOnly = model.devices.systemInputDevices.first(where: { model.devices.device(withUID: $0.uid) == nil }) {
            #expect(errorCode(try call("PUT", "/v1/default-output", body: #"{"deviceUID":"\#(inputOnly.uid)"}"#))
                    == "device_not_found")  // the microphone isn't an output
        }
        #expect(try call("GET", "/v1/default-output").status == .methodNotAllowed)
        #expect(outputWrites.ids.isEmpty)
    }

    /// The writer gets the device (a recorder here); the answer is the input as listed.
    @Test func putDefaultInputWritesItAndAnswersWithTheInput() throws {
        guard let (uid, _) = try mic() else { return }
        let input = try decode(API.Device.self, try call("PUT", "/v1/default-input", body: #"{"deviceUID":"\#(uid)"}"#))
        #expect(input.uid == uid)
        #expect(inputWrites.ids == [try #require(try AudioObjectID.deviceID(forUID: uid))])
    }

    @Test func putDefaultInputErrors() throws {
        #expect(errorCode(try call("PUT", "/v1/default-input", body: "nope")) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/default-input", body: #"{"deviceUID":""}"#)) == "invalid_body")
        let unknown = try call("PUT", "/v1/default-input", body: #"{"deviceUID":"Unplugged:1"}"#)
        #expect(unknown.status == .badRequest)
        #expect(errorCode(unknown) == "device_not_found")
        if let outputOnly = model.devices.systemDevices.first(where: { $0.inputChannels == 0 }) {
            #expect(errorCode(try call("PUT", "/v1/default-input", body: #"{"deviceUID":"\#(outputOnly.uid)"}"#))
                    == "device_not_found")  // the speakers aren't an input
        }
        #expect(try call("GET", "/v1/default-input").status == .methodNotAllowed)
        #expect(inputWrites.ids.isEmpty)
    }

    /// Goes to the input's own watcher, not the output side of the same device; setting the gain never unmutes.
    @Test func putInputVolumeSetsThatInputsGainAndMute() throws {
        guard let (uid, watcher) = try mic() else { return }
        let muted = try decode(API.Device.self, try call("PUT", inputVolumePath(uid), body: #"{"muted":true}"#))
        #expect(muted.muted == true)
        let quieter = try decode(API.Device.self, try call("PUT", inputVolumePath(uid), body: #"{"volume":0.3}"#))
        #expect(quieter.volume == 0.3)
        #expect(quieter.muted == true)
        #expect(watcher.log == ["mute", "volume 0.3"])
        if let output = model.deviceVolumes[uid] as? FakeDeviceVolume {  // a headset's speaker side: untouched
            #expect(output.log.isEmpty)
        }
    }

    @Test func putInputVolumeErrors() throws {
        let missing = try call("PUT", inputVolumePath("Unplugged:Device, Inc.:1"), body: #"{"volume":0.5}"#)
        #expect(missing.status == .notFound)
        #expect(errorCode(missing) == "device_not_found")
        guard let (uid, watcher) = try mic() else { return }
        #expect(errorCode(try call("PUT", inputVolumePath(uid), body: #"{"volume":1.5}"#)) == "invalid_volume")
        #expect(errorCode(try call("PUT", inputVolumePath(uid), body: "nope")) == "invalid_body")
        #expect(try call("GET", inputVolumePath(uid)).status == .methodNotAllowed)
        watcher.current?.muted = nil  // a mic without mute
        #expect(errorCode(try call("PUT", inputVolumePath(uid), body: #"{"muted":true}"#)) == "volume_unsupported")
        #expect(watcher.log.isEmpty)
    }

    /// Hiding an input marks it in `inputDevices` and lists it in `hiddenInputs`, never in the outputs' lists.
    @Test func hideAndShowAnInput() throws {
        guard let (uid, _) = try mic() else { return }
        let path = "/v1/hidden-inputs/" + uid.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let hidden = try decode(API.HiddenDevice.self, try call("PUT", path))
        #expect(hidden.deviceUID == uid)
        #expect(hidden.isConnected)

        let state = try decode(API.State.self, call("GET", "/v1/state"))
        #expect(state.hiddenInputs.map(\.deviceUID) == [uid])
        #expect(state.inputDevices.first { $0.uid == uid }?.isHidden == true)
        #expect(state.hiddenDevices.isEmpty)
        #expect(state.devices.allSatisfy { !$0.isHidden })

        #expect(try call("DELETE", path).status == .noContent)
        #expect(try call("DELETE", path).status == .noContent)  // not hidden: still fine
        #expect(model.store.hiddenInputs.isEmpty)
    }

    /// An input-only device (the MacBook mic) can be renamed too; the answer is the input.
    @Test func putDeviceNameRenamesAnInputOnlyDevice() throws {
        guard let mic = model.devices.systemInputDevices.first(where: { $0.outputChannels == 0 }) else { return }
        let renamed = try decode(API.Device.self, try call("PUT", deviceNamePath(mic.uid), body: #"{"name":"Desk Mic"}"#))
        #expect(renamed.name == "Desk Mic")
        #expect(renamed.systemName == mic.systemName)
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: mic.uid, deviceName: mic.systemName,
                                                              name: "Desk Mic")])
        let listed = try decode(API.State.self, call("GET", "/v1/state")).inputDevices.first { $0.uid == mic.uid }
        #expect(listed?.name == "Desk Mic")
    }

    // MARK: Active audio device

    @Test func putActiveDeviceSavesItWithItsNameAndStateShowsIt() throws {
        #expect(try decode(API.State.self, call("GET", "/v1/state")).activeAudioDevice == nil)

        let response = try call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#)
        #expect(response.status == .ok)
        let expected = API.ActiveAudioDevice(deviceUID: speakers.uid, deviceName: speakers.name, isConnected: true,
                                             volume: nil, muted: nil,  // the fake active volume has no device
                                             volumeKeys: "needs-accessibility")
        #expect(try decode(API.ActiveAudioDevice.self, response) == expected)
        #expect(model.store.activeAudioDevice == ActiveAudioDevice(deviceUID: speakers.uid, deviceName: speakers.name))
        #expect(try decode(API.State.self, call("GET", "/v1/state")).activeAudioDevice == expected)
    }

    /// A renamed device has its name everywhere in the state, and macOS's in `systemName`.
    @Test func aRenamedDeviceHasItsNameEverywhere() throws {
        try model.setDeviceName("Desk", uid: speakers.uid)
        try model.setDeviceHidden(true, uid: speakers.uid)
        try model.setActiveAudioDevice(uid: speakers.uid)
        _ = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        try model.setDeviceName("Fake Desk", uid: "FakeSpeakers")  // the System Volume's fake device

        let state = try decode(API.State.self, call("GET", "/v1/state"))
        let device = try #require(state.devices.first { $0.uid == speakers.uid })
        #expect(device.name == "Desk")
        #expect(device.systemName == speakers.systemName)
        #expect(state.hiddenDevices.map(\.deviceName) == ["Desk"])
        #expect(state.activeAudioDevice?.deviceName == "Desk")
        #expect(state.rules.first?.deviceName == "Desk")
        #expect(state.systemVolume?.deviceName == "Fake Desk")
        // settings.json still remembers macOS's names.
        #expect(model.store.activeAudioDevice?.deviceName == speakers.systemName)
        #expect(model.store.hiddenDevices.map(\.deviceName) == [speakers.systemName])
    }

    /// Unplugged, a renamed device is still called by its name.
    @Test func anUnpluggedRenamedDeviceKeepsItsName() throws {
        try model.store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "Unplugged", deviceName: "EarPods"))
        try model.setDeviceName("Desk EarPods", uid: "Unplugged")
        #expect(try decode(API.State.self, call("GET", "/v1/state")).activeAudioDevice?.deviceName == "Desk EarPods")
    }

    /// An unplugged active device stays set, named from what settings.json remembers.
    @Test func anUnpluggedActiveDeviceKeepsItsRememberedName() throws {
        try model.store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "Unplugged", deviceName: "EarPods"))
        let state = try decode(API.State.self, call("GET", "/v1/state"))
        let active = try #require(state.activeAudioDevice)
        #expect(active.deviceUID == "Unplugged")
        #expect(active.deviceName == "EarPods")
        #expect(!active.isConnected)
        #expect(active.volume == nil)
    }

    @Test func deleteActiveDeviceClearsItAndIsIdempotent() throws {
        _ = try call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#)
        #expect(try call("DELETE", "/v1/active-device").status == .noContent)
        #expect(model.store.activeAudioDevice == nil)
        #expect(try call("DELETE", "/v1/active-device").status == .noContent)  // nothing set: still fine
    }

    @Test func activeDeviceErrors() throws {
        #expect(try errorCode(call("PUT", "/v1/active-device", body: "nope")) == "invalid_body")
        #expect(try errorCode(call("PUT", "/v1/active-device", body: "{}")) == "invalid_body")
        #expect(try errorCode(call("PUT", "/v1/active-device", body: #"{"deviceUID":""}"#)) == "invalid_body")
        #expect(try errorCode(call("PUT", "/v1/active-device", body: #"{"deviceUID":"NoSuchDevice"}"#)) == "device_not_found")
        #expect(try call("GET", "/v1/active-device").status == .methodNotAllowed)
        #expect(model.store.activeAudioDevice == nil)  // no failed call changed anything
    }

    @Test func activeDeviceFieldNamesAreTheContract() throws {
        activeVolume.current = DeviceVolume(deviceUID: speakers.uid, deviceName: speakers.name, volume: 0.25, muted: false)
        _ = try call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#)
        let json = try #require(try JSONSerialization.jsonObject(with: call("GET", "/v1/state").body) as? [String: Any])
        let active = try #require(json["activeAudioDevice"] as? [String: Any])
        #expect(Set(active.keys) == ["deviceUID", "deviceName", "isConnected", "volume", "muted", "volumeKeys"])
    }

    /// The PUT points the active volume control at the device before answering, so the answer has its volume.
    @Test func activeDeviceVolumeFollowsTheSettingAndShowsInState() throws {
        activeVolume.current = DeviceVolume(deviceUID: speakers.uid, deviceName: speakers.name, volume: 0.25, muted: true)
        let response = try decode(API.ActiveAudioDevice.self,
                                  call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#))
        #expect(activeVolume.target == .device(uid: speakers.uid))
        #expect(response.volume == 0.25)
        #expect(response.muted == true)

        _ = try call("DELETE", "/v1/active-device")
        #expect(activeVolume.target == nil)
    }

    /// While the volume control still describes another device (just after a change), the state leaves it out
    /// rather than show that device's level.
    @Test func activeDeviceVolumeFromAnotherDeviceIsLeftOut() throws {
        try model.store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: speakers.uid, deviceName: speakers.name))
        activeVolume.current = DeviceVolume(deviceUID: "SomethingElse", deviceName: "Else", volume: 0.9, muted: false)
        let active = try #require(try decode(API.State.self, call("GET", "/v1/state")).activeAudioDevice)
        #expect(active.volume == nil)
        #expect(active.muted == nil)
    }

    // MARK: Volume keys

    /// Picking a device is when to ask for Accessibility; the answer says the keys aren't ours yet.
    @Test func putActiveDeviceAsksForAccessibilityWhenNeeded() throws {
        let response = try decode(API.ActiveAudioDevice.self,
                                  call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#))
        #expect(accessibility.prompts == 1)
        #expect(response.volumeKeys == "needs-accessibility")
        #expect(!keyTap.isRunning)
    }

    @Test func withAccessibilityThePutTakesTheKeysAndDeleteGivesThemBack() throws {
        accessibility.trusted = true
        model.accessibility.refresh()
        let response = try decode(API.ActiveAudioDevice.self,
                                  call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#))
        #expect(accessibility.prompts == 0)
        #expect(response.volumeKeys == "active")
        #expect(keyTap.isRunning)

        #expect(try call("DELETE", "/v1/active-device").status == .noContent)
        #expect(!keyTap.isRunning)  // already before the 204
    }

    @Test func aRefusedTapIsReported() throws {
        accessibility.trusted = true
        model.accessibility.refresh()
        keyTap.refuses = true
        let response = try decode(API.ActiveAudioDevice.self,
                                  call("PUT", "/v1/active-device", body: #"{"deviceUID":"\#(speakers.uid)"}"#))
        #expect(response.volumeKeys == "tap-failed")
    }

    // MARK: Events

    /// The whole chain with the fakes: a change anywhere in the state reaches an open stream as a new `state` event.
    @Test func theEventStreamSendsTheStateThenEachChange() async throws {
        let response = try call("GET", "/v1/events")
        #expect(response.status == .ok)
        #expect(response.headers.contains { $0.name == "Content-Type" && $0.value.hasPrefix("text/event-stream") })
        var iterator = try #require(response.events).makeAsyncIterator()

        var event = await iterator.next()
        #expect(try state(from: event) == (try decode(API.State.self, try call("GET", "/v1/state"))))

        systemVolume.current?.volume = 0.2                 // e.g. the volume keys
        event = await iterator.next()
        #expect(try state(from: event).systemVolume?.volume == 0.2)

        _ = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        event = await iterator.next()
        #expect(try state(from: event).rules.map(\.bundleId) == ["com.example.app"])
    }

    /// The `data:` line of a `state` event, decoded.
    private func state(from event: String?) throws -> API.State {
        let event = try #require(event)
        let json = try #require(event.split(separator: "\n").first { $0.hasPrefix("data: ") }?.dropFirst(6))
        return try JSONDecoder().decode(API.State.self, from: Data(json.utf8))
    }

    // MARK: DELETE

    @Test func deleteStopsTheRouteAndIsIdempotent() throws {
        _ = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid))
        #expect(backend.running.count == 1)

        #expect(try call("DELETE", "/v1/rules/com.example.app").status == .noContent)
        #expect(backend.running.isEmpty)
        #expect(model.store.rules.isEmpty)
        #expect(try call("DELETE", "/v1/rules/com.example.app").status == .noContent)   // again: still fine
    }

    // MARK: Routing

    @Test func wrongMethodIs405WithAllow() throws {
        let response = try call("POST", "/v1/state")
        #expect(response.status == .methodNotAllowed)
        #expect(response.headers.contains { $0.name == "Allow" && $0.value == "GET" })

        let rules = try call("GET", "/v1/rules/com.example.app")
        #expect(rules.headers.contains { $0.name == "Allow" && $0.value == "PUT, DELETE" })
    }

    @Test func unknownPathIs404() throws {
        let response = try call("GET", "/v2/state")
        #expect(response.status == .notFound)
        #expect(errorCode(response) == "not_found")
    }

    @Test(arguments: [
        ("com.apple.Music", true), ("com.google.Chrome.helper", true), ("org.foo_bar-baz", true),
        ("", false), ("has space", false), ("a/b", false), ("åäö.app", false),
    ])
    func bundleIDValidation(bundleID: String, valid: Bool) {
        #expect(APIServer.isValidBundleID(bundleID) == valid)
    }
}
