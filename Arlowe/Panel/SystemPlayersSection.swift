import ArloweCore
import SwiftUI

/// Turns the other apps' players on and off (`SystemPlayers`; their rows are in Currently Playing). An accordion like
/// `MCPSection`: collapsed by default, with an "On" badge.
///
/// Turning it on asks first, because it relies on a way into macOS that Apple doesn't support. Turning it off doesn't.
struct SystemPlayersSection: View {
    let panel: PanelModel
    @State private var confirmingEnable = false
    @State private var isCollapsed = Collapsible.isCollapsed(.systemPlayers, default: true)

    private var isOn: Bool { panel.app.store.settings.showSystemPlayers }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CollapsibleContent(isCollapsed: isCollapsed, spacing: 6) {
                Text("Shows other apps in Currently Playing too, like Podcasts or Safari.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .firstTextBaseline) {
                    Text("Show System Players").font(.callout)
                    Spacer()
                    Toggle("Show System Players", isOn: Binding(
                        get: { isOn },
                        set: { newValue in
                            if newValue { confirmingEnable = true } else { set(false) }
                        }
                    ))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }

                if isOn, panel.systemPlayers.state == .unavailable {
                    Text("⚠ This doesn't work on this Mac right now. A macOS update may have blocked it.")
                        .font(.caption2).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { panel.startSystemPlayersIfOn() }
                }
            }
        }
        .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .systemPlayers) }
        .confirmationDialog("Show what other apps play?", isPresented: $confirmingEnable, titleVisibility: .visible) {
            Button("Turn On") { set(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("""
                Arlowe will read what any app on this Mac plays: the title, artist, cover art and position. The \
                buttons control that app. Only while this panel is open, and nothing leaves your Mac.

                It uses a part of macOS that Apple doesn't offer to other apps, through the perl program that comes \
                with macOS. A macOS update may stop it from working. Everything else in Arlowe keeps working.
                """)
        }
    }

    private var header: some View {
        Button {
            withAnimation(Collapsible.animation) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                SectionTitle("System Players")
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                if isOn {
                    Badge("On", tint: .accentColor)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show System Players settings" : "Hide System Players settings")
        .accessibilityLabel("System Players")
        .accessibilityValue(isCollapsed ? "collapsed" : "expanded")
    }

    private func set(_ show: Bool) {
        do {
            try panel.setShowSystemPlayers(show)
        } catch {
            Log.rules.error("Couldn't save the System Players setting: \(error.localizedDescription, privacy: .public)")
        }
    }
}
