import SwiftUI

/// Show or hide Arlowe's own volume overlay, and where it appears. Mirrors `MCPSection`'s accordion shape:
/// collapsed by default, with the two settings (`showVolumeHUD`, `volumeHUDPosition`) written through
/// `RulesStore.setSettings` just like the MCP tier toggles.
///
/// The Position row dims while the overlay is off, so the picked position stays visible but is clearly inert.
struct VolumeOverlaySection: View {
    let model: AppModel
    @State private var isCollapsed = Collapsible.isCollapsed(.volumeOverlay, default: true)

    private var settings: Settings { model.store.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CollapsibleContent(isCollapsed: isCollapsed, spacing: 6) {
                Text("Arlowe's own overlay when the volume keys change the active audio device.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .firstTextBaseline) {
                    Text("Show Volume Overlay").font(.callout)
                    Spacer()
                    Toggle("Show Volume Overlay", isOn: Binding(
                        get: { settings.showVolumeHUD },
                        set: { newValue in update { $0.showVolumeHUD = newValue } }
                    ))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }

                HStack(alignment: .firstTextBaseline) {
                    Text("Position").font(.callout)
                    Picker("Position", selection: Binding(
                        get: { settings.volumeHUDPosition },
                        set: { newValue in update { $0.volumeHUDPosition = newValue } }
                    )) {
                        Text("Left").tag(VolumeHUDPosition.topLeft)
                        Text("Middle").tag(VolumeHUDPosition.topMiddle)
                        Text("Right").tag(VolumeHUDPosition.topRight)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .disabled(!settings.showVolumeHUD)
                .opacity(settings.showVolumeHUD ? 1 : 0.5)
            }
        }
        .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .volumeOverlay) }
    }

    private var header: some View {
        Button {
            withAnimation(Collapsible.animation) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                SectionTitle("Volume Overlay")
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show Volume Overlay settings" : "Hide Volume Overlay settings")
        .accessibilityLabel("Volume Overlay")
        .accessibilityValue(isCollapsed ? "collapsed" : "expanded")
    }

    private func update(_ change: (inout Settings) -> Void) {
        var updated = model.store.settings
        change(&updated)
        do {
            try model.store.setSettings(updated)
        } catch {
            Log.rules.error("Couldn't save Volume Overlay settings: \(error.localizedDescription, privacy: .public)")
        }
    }
}
