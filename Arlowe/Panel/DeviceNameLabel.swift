import SwiftUI

/// A device's name in the menu bar panel, which turns into a text field while it's being renamed (right-click ▸
/// Rename…), the way Finder renames a file in place.
///
/// - Return, or clicking another control (the field loses focus): saves what's typed. Blank, or macOS's own name, goes
///   back to macOS's name (`RulesStore.setName` decides; this view just hands over the text).
/// - Esc: leaves the name as it was.
///
/// Which device is being renamed is the panel's state (one at a time); the text being typed and the focus are this
/// view's own, so they start fresh each time.
struct DeviceNameLabel: View {
    /// The name shown now: the user's, else macOS's.
    let name: String
    /// macOS's name: the field's placeholder (what an empty field goes back to), and the tooltip of a renamed device.
    let systemName: String
    @Binding var isEditing: Bool
    let onRename: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if isEditing {
            TextField(systemName, text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { finish(save: true) }
                .onExitCommand { finish(save: false) }
                .onChange(of: isFocused) { _, focused in
                    if !focused { finish(save: true) }
                }
                .task {
                    // In `.task`, not `onAppear`: focus can only move once the field is in the window. macOS selects
                    // all of the text when a field takes focus, so typing replaces the old name.
                    draft = name
                    isFocused = true
                }
        } else {
            Text(verbatim: name)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(name == systemName ? "" : "macOS name: \(systemName)")
        }
    }

    /// Ends the rename once: Return is followed by the focus loss, which must not save a second time.
    private func finish(save: Bool) {
        guard isEditing else { return }
        isEditing = false
        if save { onRename(draft) }
    }
}
