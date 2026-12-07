# Spike notes: bundle-ID process taps (steps 1.4–1.5)

Setup: macOS 26.5.1, MacBook Pro Speakers (built-in) + EarPods (USB, 44.1 kHz). Tap = `CATapDescription(stereoMixdownOfProcesses: [])`
with `bundleIDs = [id]`, `isProcessRestoreEnabled = true`, `.mutedWhenTapped`, private. Aggregate = output device (clock) + tap,
stacked, tap auto-start.

| # | Experiment | Result |
|---|---|---|
| a | Music → EarPods: audio moves, speakers silent | ✅ **Works.** Heard in EarPods, speakers silent. Peak ≈ 0.6–0.74, callbacks steady. |
| b | Quit and relaunch Music while routed: does the route restore itself? | ✅ **Yes.** After ⌘Q + relaunch, Music plays in the EarPods again without rebuilding anything. `processRestoreEnabled` works. |
| c | Create the route before Music is running | ✅ **Yes.** Tap + aggregate are created without errors while Music isn't running. Music plays in the EarPods once launched. |
| d | Safari / WebKit WebContent / Chrome / Chrome Helper | Safari: tapping `com.apple.Safari` → **nothing moves**. Chrome: `com.google.Chrome.helper` → **works**. So a bundle-ID tap only catches processes whose *own* bundle ID matches; helpers aren't included automatically. Safari's audio is played by **`com.apple.WebKit.GPU`** (the only `▶ PLAYING` process), but a bundle-ID tap on `com.apple.WebKit.GPU` → **no audio either**. **Process-object tap on Safari's GPU process (object 124) → works ✅.** Responsible-PID lookup maps it to Safari (pid 28022 → Safari 28000), while *another* `com.apple.WebKit.GPU` process belongs to **Raycast** (22479 → 22465): bundle IDs of shared WebKit helpers can't tell apps apart. Chrome helpers → Google Chrome. `com.google.Chrome` alone → no audio (audio is in the helper). `Chrome + Helper` in one tap (several bundle IDs): **works ✅** (verified in step 2.2 via the Debug menu). |
| e | IOProc buffer layout | EarPods: **1 input buffer (the tap, 2 ch)**, 1 output buffer (2 ch), 512 frames/cycle, ~86 cycles/s → 44.1 kHz. Aggregate reports **1 input / 1 output stream**: the EarPods' mic is not part of it. Tap format: 48 kHz, 2 ch, flags 0x9 (Float32, packed/interleaved). **Tap 48 kHz vs device 44.1 kHz → the aggregate converts the rate itself** (same 512 frames in and out). |
| f | Mic indicator when routing to EarPods | ✅ **No orange (mic) dot.** A **purple** dot (system audio recording) appears; expected for any process tap. It names Xcode because Xcode launched the app. |
| g | Permission denied: error or silence? | **Silence, no error.** Tap + aggregate + IOProc are all created and the route looks active, but the tap delivers only zeros (`peak SILENT`). → The Router must check permission (TCC preflight) itself and refuse to route when it isn't granted. "Open Privacy Settings…" opens the right pane ✅. **And the app is muted everywhere**: `.mutedWhenTapped` still applies, so a route without permission silences the app. → **Hard rule: never create a tap unless permission is `granted`.** |

## Observations
- 2026-12-07: on the first run the `kAudioTapPropertyFormat` log line was missing (`try?` hid the reason). With error logging added it read fine on every later run. Not reproduced.
- Consequence for step 2.2: disabling hardware input streams (`IOProcStreamUsage`) looks **unnecessary** with this aggregate config (the mic isn't included). Re-check before building it.
- Trap found: `let pid: pid_t = (try? obj.read(sel)) ?? -1` infers `T = pid_t?` (5 bytes) → size error hidden by `try?`. Debug assert added in `read<T>`; pass `as:` explicitly.
- Callback math: Δcallbacks ≈ 172 per 2 s; 172/2 × 512 = 44,032 ≈ 44.1 kHz.
- Trap found (step 2.5): a listener on `kAudioProcessPropertyIsRunningOutput` registers fine (status 0) but **never fires**; only `kAudioProcessPropertyIsRunning` notifies (on output start and stop too). Verified with a probe that started/stopped an `AVAudioEngine` while watching its own process object. ProcessMonitor listens on `IsRunning` and reads `IsRunningOutput`.

## Consequences so far
- One tap per rule, created once, survives app relaunches. The Router does **not** need to watch for process launches to
  rebuild taps. ProcessMonitor is still useful for the "Playing Now" list
  and the `waiting-for-app` status, but not for keeping routes alive.

## Decision (step 1.6, 2026-12-07): hybrid taps

Keep bundle-ID taps (decision 11) as the default, and add process-object taps only where bundle IDs can't work.

A rule `app → device` turns into up to two taps, each its own `RouteSession` (aggregate) on the same device:

1. **Bundle tap** (always): `bundleIDs = [app] + helper IDs that start with the app's ID` (e.g. `com.google.Chrome.helper`),
   `processRestoreEnabled`. Survives relaunches and is in place before the app's first sound.
   - Helper IDs are learned from ProcessMonitor (responsible PID → app), stored with the rule so the next launch taps them from
     the start, and the tap is rebuilt when a new one is learned.
   - One tap holds several bundle IDs (verified in step 2.2), so this is a single tap.
2. **Object tap** (only when needed): for audio processes attributed to the app whose bundle ID is **shared** (doesn't start with
   the app's ID, e.g. `com.apple.WebKit.GPU` for Safari). Process objects die with the process, so the Router rebuilds this tap
   whenever that set of processes changes.

Hard rules from the spike:
- **Never create taps unless permission is `granted`** (1.5g: denied = silent *and* muted everywhere).
- Hardware-input disabling (`IOProcStreamUsage`) isn't needed with this aggregate setup (1.5e/f); only revisit if a device shows a mic dot.

## Orphans and crash cleanup (step 2.7, 2026-12-07)
Probe: one process creates a private and a public aggregate (no tap), a second process lists devices, then the
creator is killed with `kill -9`.

| | Creator sees it | Other process sees it | After `kill -9` of creator |
|---|---|---|---|
| private aggregate (what we create) | ✓ | ✗ | not visible to anyone |
| public aggregate | ✓ | ✓ | **still there** (real orphan, until destroyed) |

Also seen: the device list updates asynchronously. Right after a create or destroy, the same process can still read
the old list for a moment.

Consequences:
- A launch-time sweep by name can only ever find **public** aggregates. Kept as cheap
  insurance (`OrphanCleanup`), but it doesn't address `kill -9` with private aggregates.
- The SDK header says a private aggregate "is not persistent across launches of the process that created it". Whether
  coreaudiod also drops the private **tap** right away (so a `.mutedWhenTapped` app is audible again) is checked by ear:
  route Music, `kill -9` AudioRouter → does Music come back on the speakers? **Yes ✅** (verified 2026-12-07). Supporting
  evidence: after relaunch the new route got the *same* object IDs (tap 142, aggregate 143), so the HAL had destroyed
  and recycled the old ones. **Decision: no signal-handler CrashGuard.** coreaudiod drops a dead process's private tap
  and aggregate by itself, and destroying them from inside a signal handler would be IPC from a
  context where that isn't safe.
- Clean exits (Quit, SIGTERM, SIGINT) are handled by `Shutdown`: signals arrive through a `DispatchSource` (ordinary
  code on the main queue, not a signal handler), all paths end in `willTerminate`, which stops routes and waits for
  their teardown.
