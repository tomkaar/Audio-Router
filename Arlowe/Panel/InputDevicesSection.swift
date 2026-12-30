import AppKit
import ArloweCore
import SwiftUI

/// The panel's Input Devices section (phase 12), built like Output Devices: one row per microphone, the default input
/// first, each with **its own** gain slider and mute button, so any input can be turned down or muted, not only the
/// one in use.
///
/// - The default input (what most apps record from) has the *Default* badge. It's chosen with right-click ▸ Use as
///   Input, or the 🎙 checklist on the title.
/// - 👁 on the title: Show in Lists for inputs. Hiding an input is separate from hiding the same device's output.
/// - Right-click: Use as Input, Rename… (one name per device, shared with its output row), Hide Input.
/// - The gain slider never unmutes a muted mic (`AppModel.setInputVolume`): unmuting is its own click.
///
/// Its own view, not more of `StatusMenu` (already long); it shares the row pieces: `LevelControls` (in input mode),
/// `DeviceIconMenu`, `DeviceNameLabel`, `Badge`, and `StatusMenu.perform`.
struct InputDevicesSection: View {
    let model: AppModel

    @State private var isCollapsed = Collapsible.isCollapsed(.inputDevices)
    /// The input whose name is a text field right now; nil = none. As in Output Devices.
    @State private var renamingUID: String?

    private var monitor: AudioDevices { model.devices }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                CollapsibleTitle(title: "Input Devices", count: shownInputs.count, isCollapsed: $isCollapsed)
                Spacer()
                visibilityMenu
                defaultInputMenu
            }
            CollapsibleContent(isCollapsed: isCollapsed) {
                if shownInputs.isEmpty {
                    Text("No input devices").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(shownInputs) { device in
                    inputRow(device)
                }
            }
        }
        .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .inputDevices) }
        // The panel closed: drop a rename that wasn't finished (as Output Devices does).
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            renamingUID = nil
        }
    }

    /// The connected inputs, the default first. Hidden ones are left out, unless it's the default input.
    private var shownInputs: [AudioDevice] {
        let defaultUID = monitor.defaultInputUID
        let shown = monitor.inputDevices.filter { !model.store.isInputHidden(deviceUID: $0.uid) || $0.uid == defaultUID }
        return shown.filter { $0.uid == defaultUID } + shown.filter { $0.uid != defaultUID }
    }

    /// Icon, name, badges, then the input's own gain and mute.
    private func inputRow(_ device: AudioDevice) -> some View {
        let uid = device.uid
        let isDefault = uid == monitor.defaultInputUID
        let isHidden = model.store.isInputHidden(deviceUID: uid)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                DeviceIconMenu(model: model, device: device, automaticSymbol: Self.symbol(for: device.transport))
                DeviceNameLabel(name: device.name, systemName: device.systemName, isEditing: Binding(
                    get: { renamingUID == uid },
                    set: { if !$0 { renamingUID = nil } }
                )) { name in
                    StatusMenu.perform { try model.setDeviceName(name, uid: uid) }
                }
                if isDefault { Badge("Default") }
                if isHidden { Badge("Hidden") }
                Spacer(minLength: 0)
            }
            if let level = model.inputLevel(uid: uid) {
                LevelControls(volume: level.volume, muted: level.muted, isInput: true) {
                    StatusMenu.perform { try model.toggleInputMute(uid: uid) }
                } onChange: { volume in
                    StatusMenu.perform { try model.setInputVolume(volume, uid: uid) }
                }
            }
        }
        .font(.callout)
        .help(device.transport.isBluetooth
              ? "Using a Bluetooth headset's microphone lowers its playback quality while the mic is in use" : "")
        .contextMenu {
            Button("Use as Input") { StatusMenu.perform { try model.setDefaultInput(uid: uid) } }
                .disabled(isDefault)
            Divider()
            Button("Rename…") { renamingUID = uid }
            if model.store.customName(forDeviceUID: uid) != nil {
                Button("Reset to macOS Name (\(device.systemName))") {
                    StatusMenu.perform { try model.setDeviceName(nil, uid: uid) }
                }
            }
            Divider()
            Button(isHidden ? "Show Input" : "Hide Input") {
                StatusMenu.perform { try model.setInputHidden(!isHidden, uid: uid) }
            }
        }
    }

    /// 🎙 on the title: which input is the default, as a checklist (the checked one). Picking one makes it the
    /// default input. Hidden inputs are left out, unless it's the default.
    private var defaultInputMenu: some View {
        let choices = Self.inputChoices(devices: monitor.inputDevices, defaultInputUID: monitor.defaultInputUID,
                                        isHidden: { model.store.isInputHidden(deviceUID: $0) })
        return Menu {
            Section("Use as Input") {
                ForEach(choices, id: \.deviceUID) { choice in
                    Toggle(choice.title, isOn: Binding(
                        get: { choice.isChecked },
                        set: { _ in StatusMenu.perform { try model.setDefaultInput(uid: choice.deviceUID) } }
                    ))
                }
            }
        } label: {
            Image(systemName: "mic").foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Which input apps record from")
    }

    /// 👁 on the title: Show in Lists for inputs, the same checklist as for outputs (unplugged hidden ones included),
    /// on the hidden *inputs*.
    private var visibilityMenu: some View {
        let choices = StatusMenu.visibilityChoices(devices: monitor.inputDevices, defaultOutputUID: monitor.defaultInputUID,
                                                   hidden: model.store.hiddenInputs,
                                                   unpluggedName: { model.deviceName(uid: $0) })
        return Menu {
            Section("Show in Lists") {
                ForEach(choices, id: \.deviceUID) { choice in
                    Toggle(choice.title, isOn: Binding(
                        get: { choice.isShown },
                        set: { shown in StatusMenu.perform { try model.setInputHidden(!shown, uid: choice.deviceUID) } }
                    ))
                }
            }
        } label: {
            Image(systemName: model.store.hiddenInputs.isEmpty ? "eye" : "eye.slash")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Which inputs are shown")
    }

    /// One line of the 🎙 menu.
    struct InputChoice: Equatable {
        let deviceUID: String
        let title: String
        let isChecked: Bool
    }

    /// The default input first (checked), then the others; a hidden input only if it's the default.
    nonisolated static func inputChoices(devices: [AudioDevice], defaultInputUID: String?,
                                         isHidden: (String) -> Bool) -> [InputChoice] {
        let defaultFirst = devices.filter { $0.uid == defaultInputUID } + devices.filter { $0.uid != defaultInputUID }
        return defaultFirst
            .filter { $0.uid == defaultInputUID || !isHidden($0.uid) }
            .map { InputChoice(deviceUID: $0.uid, title: $0.name, isChecked: $0.uid == defaultInputUID) }
    }

    /// An input's automatic icon: a mic, or what the transport says (the Mac itself, a headset, a display's mic).
    nonisolated static func symbol(for transport: AudioDevice.Transport) -> String {
        switch transport {
        case .builtIn: "laptopcomputer"
        case .bluetooth, .bluetoothLE: "headphones"
        case .hdmi, .displayPort, .thunderbolt: "display"
        case .airPlay, .usb, .virtual, .aggregate, .other: "mic"
        }
    }
}
