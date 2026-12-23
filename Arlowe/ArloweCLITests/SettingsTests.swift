import ArgumentParser
import Testing

/// `arlowe settings` (step 15.4).
struct SettingsTests {
    let onTopRight = API.Settings(showVolumeHUD: true, volumeHUDPosition: .topRight)
    let offTopLeft = API.Settings(showVolumeHUD: false, volumeHUDPosition: .topLeft)

    @Test func overlaySendsOnlyItsField() {
        let plan = SettingsPlan.overlay(.off, current: onTopRight)
        #expect(plan.requests.map(\.action) == [.putSettings(API.PutSettings(showVolumeHUD: false, volumeHUDPosition: nil))])
        #expect(plan.requests[0].method == "PUT" && plan.requests[0].path == "/v1/settings")
        #expect(plan.message == "The volume overlay is off. \(SettingsPlan.raycastNote)")
        #expect(SettingsPlan.overlay(.on, current: onTopRight) == Plan(requests: [], message: "The volume overlay already is on."))
    }

    @Test func positionSendsOnlyItsFieldAndSaysWhenTheOverlayIsOff() {
        let plan = SettingsPlan.position(.topMiddle, current: offTopLeft)
        #expect(plan.requests.map(\.action) == [.putSettings(API.PutSettings(showVolumeHUD: nil, volumeHUDPosition: .topMiddle))])
        #expect(plan.message == "The volume overlay shows at the top middle. It's off: `arlowe settings overlay on` shows it. \(SettingsPlan.raycastNote)")
        #expect(SettingsPlan.position(.topMiddle, current: onTopRight).message
            == "The volume overlay shows at the top middle. \(SettingsPlan.raycastNote)")
        #expect(SettingsPlan.position(.topRight, current: onTopRight).requests.isEmpty)
    }

    @Test func positionsMapToTheAPIAndBack() {
        for position in OverlayPosition.allCases { #expect(OverlayPosition(position.api) == position) }
        #expect(OverlayPosition.topLeft.api == .topLeft && OverlayPosition.topLeft.words == "top left")
    }

    @Test func showListsTheSettings() {
        #expect(SettingsView.lines(onTopRight, style: .plain) == ["Overlay   on", "Position  top right"])
    }

    @Test func parsing() throws {
        #expect(try ArloweCommand.parseAsRoot(["settings"]) is Settings.Show)
        #expect((try ArloweCommand.parseAsRoot(["settings", "overlay", "off"]) as? Settings.Overlay)?.value == .off)
        #expect((try ArloweCommand.parseAsRoot(["settings", "overlay-position", "top-left"]) as? Settings.Position)?.position == .topLeft)
        for wrong in [["settings", "overlay", "maybe"], ["settings", "overlay-position", "bottom"]] {
            #expect(ArloweCommand.exitCode(for: error(wrong)) == .validationFailure)
        }
    }

    @Test func valuesCompleteFromTheirCases() {
        #expect(OnOff.allValueStrings == ["on", "off"])
        #expect(OverlayPosition.allValueStrings == ["top-left", "top-middle", "top-right"])
    }

    private func error(_ arguments: [String]) -> any Error {
        do { _ = try ArloweCommand.parseAsRoot(arguments); return CleanExit.message("no error") } catch { return error }
    }
}
