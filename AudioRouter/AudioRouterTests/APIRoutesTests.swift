import CoreAudio
import Foundation
import Testing
@testable import AudioRouter

/// The routes, called the way the server calls them: raw HTTP text → parser → `handleAPI`. No socket (that's
/// SocketServerTests); FakeBackend instead of real taps; a temporary rules.json.
@MainActor
struct APIRoutesTests {
    let backend = FakeBackend()
    let systemVolume = FakeSystemVolume()
    let model: AppModel
    let speakers: AudioDevice

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "APIRoutesTests-\(UUID().uuidString)")
        model = AppModel(
            permission: AudioCapturePermission(preflight: { 0 }),
            store: RulesStore(fileURL: folder.appending(path: "rules.json")),
            backend: backend,
            systemVolume: systemVolume,
            socketURL: nil
        )
        model.start(requestPermission: false, permissionPollInterval: nil)
        // The default output: certainly connected, so routable.
        let uid = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()
        speakers = try #require(model.devices.device(withUID: uid))
    }

    private func call(_ method: String, _ path: String, body: String? = nil) throws -> HTTPResponse {
        var raw = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\n"
        if let body { raw += "Content-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n" }
        raw += "\r\n" + (body ?? "")
        var parser = HTTPRequestParser()
        guard case .complete(let request) = parser.append(Data(raw.utf8)) else {
            Issue.record("test request didn't parse: \(raw)")
            throw CancellationError()
        }
        return model.handleAPI(request)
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
        #expect(state.version == AudioRouterApp.version)
        #expect(state.permission == "granted")
        #expect(state.devices.contains { $0.uid == speakers.uid && $0.isDefault })
        #expect(state.devices.filter(\.isDefault).count == 1)
        #expect(state.rules.isEmpty)
    }

    /// The field names are the contract with Raycast: pin them, so a rename can't slip through.
    @Test func jsonFieldNamesAreTheContract() throws {
        _ = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        let json = try #require(try JSONSerialization.jsonObject(with: call("GET", "/v1/state").body) as? [String: Any])
        #expect(Set(json.keys) == ["version", "permission", "devices", "apps", "rules", "systemVolume"])
        let system = try #require(json["systemVolume"] as? [String: Any])
        #expect(Set(system.keys) == ["deviceUID", "deviceName", "volume", "muted"])

        let device = try #require((json["devices"] as? [[String: Any]])?.first)
        #expect(Set(device.keys) == ["uid", "name", "transport", "isDefault"])
        let rule = try #require((json["rules"] as? [[String: Any]])?.first)
        #expect(Set(rule.keys) == ["bundleId", "appName", "deviceUID", "followsSystemDefault", "deviceName", "volume",
                                   "muted", "status"])  // no "error" unless failed
    }

    // MARK: PUT

    @Test func putCreatesARuleAndAnswersWithItsFreshStatus() throws {
        let response = try call("PUT", "/v1/rules/com.example.app", body: putBody(speakers.uid, appName: "Example"))
        #expect(response.status == .ok)
        let rule = try decode(API.Rule.self, response)
        #expect(rule == API.Rule(bundleId: "com.example.app", appName: "Example", deviceUID: speakers.uid,
                                 followsSystemDefault: false, deviceName: speakers.name, volume: 1, muted: false,
                                 status: "waiting-for-app", error: nil))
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
        #expect(rule.deviceName == nil)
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
        #expect(AppModel.isValidBundleID(bundleID) == valid)
    }
}
