import SwiftUI

/// The MCP Server section of the status panel (Phase 16): a master Enable switch plus three sub-tier toggles
/// (Observe / Adjust / Route). All four default off; `arlowe mcp serve` refuses to start while Enable is off, and
/// otherwise advertises only the tools whose tier is on.
///
/// Flipping the master off→on shows a confirmation that lists what each tier grants and the cloud-forwarding caveat,
/// so the opt-in is a deliberate gesture rather than an accidental swipe. Flipping it on→off goes through without
/// confirmation (turning something off is safe). Sub-tier toggles write immediately.
///
/// Disabling the master preserves the three sub-tier values, so a user who turns MCP off for a meeting and back on
/// afterward doesn't have to re-pick the same tiers.
struct MCPSection: View {
    let model: AppModel
    @State private var confirmingEnable = false
    /// Collapsed by default: the section is settings-ish, and most users won't touch it. Remembered across launches
    /// via `Collapsible` once the header is clicked.
    @State private var isCollapsed = Collapsible.isCollapsed(.mcpServer, default: true)

    private var mcp: MCPSettings { model.store.settings.mcp }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CollapsibleContent(isCollapsed: isCollapsed, spacing: 6) {
                Text("Lets a configured AI client call Arlowe's tools. Turn on only the categories you want.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .firstTextBaseline) {
                    Text("MCP Enabled").font(.callout)
                    Spacer()
                    Toggle("MCP Enabled", isOn: Binding(
                        get: { mcp.enabled },
                        set: { newValue in
                            if newValue && !mcp.enabled {
                                // Off→on: ask first. The toggle will briefly animate to on and flip back when the
                                // binding re-reads; the sheet appears over that, and Enable commits the write.
                                confirmingEnable = true
                            } else {
                                update { $0.enabled = newValue }
                            }
                        }
                    ))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }

                tierRow(title: "Observe", hint: "Reading state, apps and devices.",
                        binding: Binding(get: { mcp.observe }, set: { newValue in update { $0.observe = newValue } }))
                tierRow(title: "Adjust", hint: "Changing volumes and mute.",
                        binding: Binding(get: { mcp.adjust }, set: { newValue in update { $0.adjust = newValue } }))
                tierRow(title: "Route", hint: "Moving apps between devices, and the default output.",
                        binding: Binding(get: { mcp.route }, set: { newValue in update { $0.route = newValue } }))
            }
        }
        .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .mcpServer) }
        .confirmationDialog("Let AI clients control Arlowe?", isPresented: $confirmingEnable, titleVisibility: .visible) {
            Button("Enable") { update { $0.enabled = true } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("""
                A configured AI client (Claude Desktop, Cursor, …) will be able to call the tools under the \
                categories you turn on below.

                • Observe — reads your audio state (apps, devices, volumes).
                • Adjust — changes volumes and mute.
                • Route — moves apps between devices, and changes the default output.

                The MCP server runs locally. Tool results are sent back to the AI client, which may forward them to \
                its cloud service. All three categories default off; turn on only what you want.
                """)
        }
    }

    /// Title row that toggles the accordion. Mirrors `CollapsibleTitle` but swaps the hidden-items count for a
    /// state badge: "On" while the master switch is on (visible in both states so you can see MCP is live without
    /// expanding), nothing when off.
    private var header: some View {
        Button {
            withAnimation(Collapsible.animation) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                SectionTitle("MCP Server")
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                if mcp.enabled {
                    Badge("On", tint: .accentColor)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show MCP Server" : "Hide MCP Server")
        .accessibilityLabel("MCP Server")
        .accessibilityValue(isCollapsed ? "collapsed" : "expanded")
    }

    @ViewBuilder private func tierRow(title: String, hint: String, binding: Binding<Bool>) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout)
                Text(hint).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle(title, isOn: binding).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
        .padding(.leading, 12)
        .disabled(!mcp.enabled)
        .opacity(mcp.enabled ? 1 : 0.5)
    }

    private func update(_ change: (inout MCPSettings) -> Void) {
        var updated = model.store.settings
        change(&updated.mcp)
        do {
            try model.store.setSettings(updated)
        } catch {
            Log.rules.error("Couldn't save MCP settings: \(error.localizedDescription, privacy: .public)")
        }
    }
}
