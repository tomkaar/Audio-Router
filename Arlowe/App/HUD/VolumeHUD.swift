import AppKit
import ArloweContracts
import ArloweCore
import Observation
import SwiftUI

/// Shows a device's level after a volume key press. A protocol so tests use a fake: a test must never open windows.
@MainActor
protocol VolumeHUDPresenting: AnyObject {
    func show(_ volume: DeviceVolume, at position: VolumeHUDPosition)
}

/// Our own volume overlay, because taking a volume key from macOS also takes away its overlay (phase 10): without
/// one, a press gives no feedback at all.
///
/// One `NSPanel`, made on first use and then reused: shown (or updated, if still visible) on every press, faded out
/// `visibleFor` after the last one. Held keys update the same panel instead of stacking new ones.
///
/// The panel is built to stay out of the way:
/// - **borderless + non-activating**: never takes focus from the app you're in, so typing continues.
/// - **ignores the mouse**: clicks go through to whatever is underneath.
/// - **status-bar level, on all Spaces, over full-screen apps** (`collectionBehavior`), like the system's overlays.
/// - **along the top, under the menu bar**, on the screen with the mouse: top right by default, where macOS 26 shows
///   its own volume overlay; top left or top middle by the `volumeHUDPosition` setting.
@MainActor
final class VolumeHUDController: VolumeHUDPresenting {
    private let content = VolumeHUDContent()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private let visibleFor: Duration

    init(visibleFor: Duration = .milliseconds(1500)) {
        self.visibleFor = visibleFor
    }

    func show(_ volume: DeviceVolume, at position: VolumeHUDPosition) {
        content.volume = volume
        let panel = self.panel ?? makePanel()
        self.panel = panel
        place(panel, at: position)
        panel.alphaValue = 1
        panel.orderFrontRegardless()  // "Regardless": we're a background app, and must not activate

        hideTask?.cancel()
        hideTask = Task { [weak self, visibleFor] in
            try? await Task.sleep(for: visibleFor)
            guard !Task.isCancelled else { return }
            self?.fadeOut()
        }
    }

    private func fadeOut() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        } completionHandler: {
            // A press during the fade brought it back to 1: leave it on screen then.
            MainActor.assumeIsolated { if panel.alphaValue == 0 { panel.orderOut(nil) } }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                            defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear  // the SwiftUI view draws the rounded background
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: VolumeHUDView(content: content))
        return panel
    }

    /// On the screen the mouse is on, so the overlay shows where you're looking on a multi-screen setup.
    private func place(_ panel: NSPanel, at position: VolumeHUDPosition) {
        guard let view = panel.contentView else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        panel.setFrame(Self.frame(size: view.fittingSize, at: position, in: screen.visibleFrame), display: true)
    }

    /// Where the overlay goes inside `visible`, a screen's visible frame: below the menu bar, beside the Dock if it's on
    /// a side, `margin` from the edges. Middle is the visible frame's middle. Pure, for tests.
    nonisolated static func frame(size: CGSize, at position: VolumeHUDPosition, in visible: CGRect,
                                  margin: CGFloat = 12) -> CGRect {
        let x = switch position {
        case .topLeft: visible.minX + margin
        case .topMiddle: visible.midX - size.width / 2
        case .topRight: visible.maxX - size.width - margin
        }
        return CGRect(x: x, y: visible.maxY - size.height - margin, width: size.width, height: size.height)
    }
}

/// What the overlay shows. Observable, so a press while it's visible updates the same view.
@MainActor
@Observable
final class VolumeHUDContent {
    var volume: DeviceVolume?
}

struct VolumeHUDView: View {
    let content: VolumeHUDContent

    /// As many segments as steps per press: one press fills or empties exactly one.
    /// The helpers below are `nonisolated`: a SwiftUI `View` is main-actor isolated, and so would its static members
    /// be, but these are pure and run anywhere (tests call them off the main actor).
    nonisolated static let segments = VolumeKey.steps

    var body: some View {
        if let volume = content.volume {
            HStack(spacing: 12) {
                Image(systemName: Self.symbol(for: volume))
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 30)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 7) {
                    Text(volume.deviceName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let level = volume.volume {
                        SegmentBar(level: level, dimmed: volume.muted == true)
                    } else {
                        Text(volume.muted == true ? "Muted" : "Unmuted").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(width: 280, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    /// The speaker symbol macOS uses for the level: slashed when muted or at 0, then 1–3 waves.
    nonisolated static func symbol(for volume: DeviceVolume) -> String {
        symbol(volume: volume.volume, muted: volume.muted)
    }

    /// The same for any level, an app's on one device included (the menu bar panel).
    nonisolated static func symbol(volume: Double?, muted: Bool?) -> String {
        guard muted != true, let level = volume, level > 0 else { return "speaker.slash.fill" }
        return switch level {
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }

    /// How full each segment is, 0…1: whole segments, then a partial one. Partial fills show the ⌥⇧ quarter steps.
    nonisolated static func fills(level: Double, segments: Int = segments) -> [Double] {
        let filled = min(max(level, 0), 1) * Double(segments)
        return (0..<segments).map { min(max(filled - Double($0), 0), 1) }
    }
}

/// The level as a row of segments, like the system overlay's.
private struct SegmentBar: View {
    let level: Double
    let dimmed: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(VolumeHUDView.fills(level: level).enumerated()), id: \.offset) { _, fill in
                Capsule()
                    .fill(.primary.opacity(0.15))
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule().fill(.primary.opacity(dimmed ? 0.35 : 0.9))
                                .frame(width: geometry.size.width * fill)
                        }
                    }
                    .clipShape(Capsule())
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}
