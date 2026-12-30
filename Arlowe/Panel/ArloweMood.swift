import AppKit
import ArloweCore
import SwiftUI

/// Arlowe, the character in the menu bar and the panel header, shows how the app is doing. One mood at a time: which one
/// is `PanelModel.arloweMood`'s call. Each mood is a template SVG in Assets.xcassets/Arlowe (`ArloweIdle`, `ArloweMuted`, …),
/// so macOS tints it for light and dark menu bars, like any system icon.
enum ArloweMood: String, CaseIterable, Sendable {
    case connecting, confused, muted, listening, idle, sleeping, happy, winking

    /// What the mood is picked from: plain facts, gathered by `PanelModel.arloweSignals`. Separate from the model so the
    /// order below is tested without CoreAudio.
    struct Signals: Equatable, Sendable {
        /// Something needs the user: a missing permission, a failed API, an unreadable settings.json, …
        var needsAttention = false
        /// The API isn't listening yet (the first moment after launch).
        var isStarting = false
        /// There's a default output to play to.
        var hasOutput = true
        /// Some app is sending audio to an output right now.
        var isPlaying = false
        /// At least some of what's playing can be heard: it reaches a device that isn't muted or at zero, and its
        /// rule (if any) doesn't mute it either. Only means something while `isPlaying`.
        var isAudible = true
    }

    /// The first that applies wins. Trouble before anything else (it's the one that needs the user), then startup.
    /// No output comes before the rest: with nothing to play to, nothing else matters. Muted is "playing, but you hear
    /// none of it", so it follows the audio, not one device: muted speakers don't matter while the music goes to the
    /// EarPods. With nothing playing there's nothing to hear or miss, so idle, whatever the volume.
    static func pick(_ signals: Signals) -> ArloweMood {
        if signals.needsAttention { return .confused }
        if signals.isStarting { return .connecting }
        if !signals.hasOutput { return .sleeping }
        if signals.isPlaying { return signals.isAudible ? .listening : .muted }
        return .idle
    }

    /// The image set in Assets.xcassets: "listening" → "ArloweListening".
    var imageName: String { "Arlowe" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// What VoiceOver says for the icon.
    var accessibilityLabel: String { "Arlowe Audio Router, \(rawValue)" }

    /// How tall Arlowe is in the menu bar, in points: about the height of the system's own glyphs there.
    static let menuBarHeight: CGFloat = 14

    /// For the menu bar. A `MenuBarExtra` label ignores most SwiftUI modifiers (`.resizable()`, `.frame`): it's turned
    /// into an `NSImage` and shown at that image's own size, so the size is set here, on the `NSImage`. The SVGs are
    /// cropped to the glyph (22 × 18), not square: the width follows from the height, keeping that shape. The SVG keeps
    /// its vector data, so it stays sharp at any size.
    var menuBarImage: NSImage {
        // `NSImage(named:)` returns one shared, cached instance. Copy it before changing its size, or every other
        // user of that image would shrink too.
        let image = (NSImage(named: imageName)?.copy() as? NSImage) ?? NSImage()
        let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
        image.size = NSSize(width: (Self.menuBarHeight * aspect).rounded(), height: Self.menuBarHeight)
        image.isTemplate = true  // set by the asset too; kept so the menu bar tints it even if that setting is lost
        return image
    }
}

/// Arlowe inside a SwiftUI view (the panel header). Unlike the menu bar label, ordinary modifiers work here. Sized by
/// height; the width follows the glyph's own shape.
struct ArloweView: View {
    let mood: ArloweMood
    var height: CGFloat = ArloweMood.menuBarHeight

    var body: some View {
        Image(mood.imageName)
            .renderingMode(.template)  // takes the foreground color, like text: dark or light with the panel
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: height)
            .accessibilityLabel(mood.accessibilityLabel)
    }
}

#Preview("Every mood") {
    HStack(spacing: 12) {
        ForEach(ArloweMood.allCases, id: \.self) { mood in
            VStack(spacing: 4) {
                ArloweView(mood: mood, height: 24)
                Text(mood.rawValue).font(.caption2)
            }
        }
    }
    .padding()
}
