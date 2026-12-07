# Spike notes: bundle-ID process taps (steps 1.4–1.5)

Setup: macOS 26.5.1, MacBook Pro Speakers (built-in) + EarPods (USB, 44.1 kHz). Tap = `CATapDescription(stereoMixdownOfProcesses: [])`
with `bundleIDs = [id]`, `isProcessRestoreEnabled = true`, `.mutedWhenTapped`, private. Aggregate = output device (clock) + tap,
stacked, tap auto-start.

| # | Experiment | Result |
|---|---|---|
| a | Music → EarPods: audio moves, speakers silent | ✅ **Works.** Heard in EarPods, speakers silent. Peak ≈ 0.6–0.74, callbacks steady. |
| b | Quit and relaunch Music while routed: does the route restore itself? | ✅ **Yes.** After ⌘Q + relaunch, Music plays in the EarPods again without rebuilding anything. `processRestoreEnabled` works. |
| c | Create the route before Music is running | ✅ **Yes.** Tap + aggregate are created without errors while Music isn't running. Music plays in the EarPods once launched. |
| d | Safari / WebKit WebContent / Chrome / Chrome Helper | Safari: tapping `com.apple.Safari` → **nothing moves**. Chrome: `com.google.Chrome.helper` → **works**. So a bundle-ID tap only catches processes whose *own* bundle ID matches; helpers aren't included automatically. Safari's audio is played by **`com.apple.WebKit.GPU`** (the only `▶ PLAYING` process), but a bundle-ID tap on `com.apple.WebKit.GPU` → **no audio either**. **Process-object tap on Safari's GPU process (object 124) → works ✅.** Responsible-PID lookup maps it to Safari (pid 28022 → Safari 28000), while *another* `com.apple.WebKit.GPU` process belongs to **Raycast** (22479 → 22465): bundle IDs of shared WebKit helpers can't tell apps apart. Chrome helpers → Google Chrome. `com.google.Chrome` alone → no audio (audio is in the helper). `Chrome + Helper` in one tap (several bundle IDs): **not verified**; the design must not depend on it (fallback: one tap per bundle ID). |
| e | IOProc buffer layout | EarPods: **1 input buffer (the tap, 2 ch)**, 1 output buffer (2 ch), 512 frames/cycle, ~86 cycles/s → 44.1 kHz. Aggregate reports **1 input / 1 output stream**: the EarPods' mic is not part of it. Tap format: 48 kHz, 2 ch, flags 0x9 (Float32, packed/interleaved). **Tap 48 kHz vs device 44.1 kHz → the aggregate converts the rate itself** (same 512 frames in and out). |
| f | Mic indicator when routing to EarPods | ✅ **No orange (mic) dot.** A **purple** dot (system audio recording) appears; expected for any process tap. It names Xcode because Xcode launched the app. |
| g | Permission denied: error or silence? | **Silence, no error.** Tap + aggregate + IOProc are all created and the route looks active, but the tap delivers only zeros (`peak SILENT`). → The Router must check permission (TCC preflight) itself and refuse to route when it isn't granted. "Open Privacy Settings…" opens the right pane ✅. **And the app is muted everywhere**: `.mutedWhenTapped` still applies, so a route without permission silences the app. → **Hard rule: never create a tap unless permission is `granted`.** |

## Observations
- 2026-12-07: on the first run the `kAudioTapPropertyFormat` log line was missing (`try?` hid the reason). With error logging added it read fine on every later run. Not reproduced.
- Consequence for step 2.2: disabling hardware input streams (`IOProcStreamUsage`) looks **unnecessary** with this aggregate config (the mic isn't included). Re-check before building it.
- Trap found: `let pid: pid_t = (try? obj.read(sel)) ?? -1` infers `T = pid_t?` (5 bytes) → size error hidden by `try?`. Debug assert added in `read<T>`; pass `as:` explicitly.
- Callback math: Δcallbacks ≈ 172 per 2 s; 172/2 × 512 = 44,032 ≈ 44.1 kHz.

## Consequences so far
- One tap per rule, created once, survives app relaunches. The Router does **not** need to watch for process launches to
  rebuild taps. ProcessMonitor is still useful for the "Playing Now" list
  and the `waiting-for-app` status, but not for keeping routes alive.
