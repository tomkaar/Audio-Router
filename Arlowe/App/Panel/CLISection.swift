import SwiftUI

/// Install / uninstall the `arlowe` command line tool from the status panel. Mirrors `MCPSection`'s accordion shape:
/// collapsed by default, with a small "On" badge in the header when the tool is installed and pointing at this copy.
///
/// The actions and privilege dance live in `CommandLineTool`; this view only drives them. Status wording and the
/// build-folder warning are kept close to what the `⋯` menu showed before (now limited to a diagnostic line there).
struct CLISection: View {
    let model: AppModel
    @State private var isCollapsed = Collapsible.isCollapsed(.commandLineTool, default: true)

    private var tool: CommandLineTool { model.commandLineTool }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CollapsibleContent(isCollapsed: isCollapsed, spacing: 6) {
                Text(verbatim: statusLine)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if tool.status != .installed, tool.status != .notOurs,
                   !LaunchAtLogin.isInstalled(bundlePath: Bundle.main.bundlePath) {
                    Text("This copy runs from a build folder: install from the copy in /Applications")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let error = tool.lastError {
                    Text(verbatim: "⚠ \(error)")
                        .font(.caption2).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    primaryButton
                    uninstallButton
                    Spacer()
                }
            }
        }
        .onChange(of: isCollapsed) { Collapsible.save(isCollapsed, .commandLineTool) }
    }

    /// Title row that toggles the accordion. Accent-tinted "On" badge only when the link points at this copy.
    private var header: some View {
        Button {
            withAnimation(Collapsible.animation) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                SectionTitle("Command Line Tool")
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                if tool.status == .installed {
                    Badge("On", tint: .accentColor)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show Command Line Tool" : "Hide Command Line Tool")
        .accessibilityLabel("Command Line Tool")
        .accessibilityValue(isCollapsed ? "collapsed" : "expanded")
    }

    @ViewBuilder private var primaryButton: some View {
        switch tool.status {
        case .notInstalled:
            Button("Install…") { Task { await tool.install() } }
                .disabled(tool.isWorking || !tool.isAvailable)
        case .otherCopy:
            Button("Point arlowe at This Copy…") { Task { await tool.install() } }
                .disabled(tool.isWorking || !tool.isAvailable)
        case .installed, .notOurs:
            EmptyView()
        }
    }

    @ViewBuilder private var uninstallButton: some View {
        switch tool.status {
        case .installed, .otherCopy:
            Button("Uninstall…") { Task { await tool.uninstall() } }
                .disabled(tool.isWorking)
        case .notInstalled, .notOurs:
            EmptyView()
        }
    }

    private var statusLine: String {
        switch tool.status {
        case .notInstalled:
            "Not installed. Adds the `arlowe` command to /usr/local/bin so you can run it from any terminal."
        case .installed:
            "Installed at \(CommandLineTool.linkPath)."
        case .otherCopy(let path):
            "\(CommandLineTool.linkPath) points at another copy (\(path)\(FileManager.default.fileExists(atPath: path) ? "" : ", gone"))."
        case .notOurs:
            "\(CommandLineTool.linkPath) is another program. Arlowe left it alone."
        }
    }
}
