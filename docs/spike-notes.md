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
  route Music, `kill -9` Arlo Audio Router → does Music come back on the speakers? **Yes ✅** (verified 2026-12-07). Supporting
  evidence: after relaunch the new route got the *same* object IDs (tap 142, aggregate 143), so the HAL had destroyed
  and recycled the old ones. **Decision: no signal-handler CrashGuard.** coreaudiod drops a dead process's private tap
  and aggregate by itself, and destroying them from inside a signal handler would be IPC from a
  context where that isn't safe.
- Clean exits (Quit, SIGTERM, SIGINT) are handled by `Shutdown`: signals arrive through a `DispatchSource` (ordinary
  code on the main queue, not a signal handler), all paths end in `willTerminate`, which stops routes and waits for
  their teardown.

## Several taps on one app (step 11.1, 2026-12-13)
Question for phase 11 (one app on several devices): can extra process taps on an app that's already routed play it
on more devices at once, each as its own independent `RouteSession` (tap + private aggregate + IOProc)?
Spike: a temporary menu toggle per device started extra sessions outside the Router (same bundle target), logging
their IOStats. Devices: MacBook Pro Speakers, EarPods (USB), Sony WH-1000XM6 (Bluetooth, ~200 ms output latency).
Apps: Music, Spotify.

| # | Experiment | Result |
|---|---|---|
| a | Rule's route + extra taps on other devices | ✅ All play at once: speakers + EarPods + WH-1000XM6 (three taps on one app). |
| b | Stop an extra tap | ✅ The others keep playing undisturbed. |
| c | Remove the rule while an extra tap runs | ✅ The extra keeps playing and the app stays silent on the default output: `.mutedWhenTapped` holds while *any* tap is on the app. |
| d | Quit + relaunch the app | ✅ All taps come back (process restore works for every tap). |
| e | Unplug one device | ✅ The others keep playing. |
| f | Change the rule's volume | ✅ Only the rule's own device changes: each session has its own ramp. |
| g | How far apart wired outputs sound | ✅ No problem reported. (Bluetooth lags by nature, ~200 ms.) |

Also learned:
- **Bluetooth output works** (first real test): as a rule's device and as an extra tap, with drift compensation off.
  A first attempt seemed silent; it was most likely the menu bug below (the toggle undone by a menu rebuild).
- **Menu trap:** the menu-bar menu (`MenuBarExtra`, menu style) is rebuilt on every change to an observed value it
  reads, even while open. Live stats updated every 2 s made it blink and close its submenus. Never show values that
  change continuously in the menu; log them.

**Decision: go for option B.** One independent route per device; no limit on the number of devices.

# Spike notes: input devices (phase 12.1, 2026-12-18)

Setup: macOS 26.5.1, MacBook Pro Microphone (built-in) + EarPods Microphone (USB). Temporary ⋯ ▸ Spike: Input Devices
(InputSpike.swift): set the default input, input gain and input mute, and listen for their change notifications. No
audio is read.

| # | Question | Result |
|---|---|---|
| a | Can the default input be set? | ✅ `kAudioHardwarePropertyDefaultInputDevice` on the system object is settable; System Settings ▸ Sound ▸ Input follows. |
| b | Input gain | ✅ Both mics: `VirtualMainVolume` ('vmvc', input scope) settable. The built-in mic has a main-element `VolumeScalar`; the **EarPods only a per-channel one (ch1)**, so vmvc is the right property (it covers both), as for outputs. |
| c | Input mute | ✅ Both mics: `kAudioDevicePropertyMute` (input scope, main element) settable. |
| d | Hardware rounding | EarPods: gain 50 % reads back **0.490** (their own dB steps), like the EarPods' output volume in phase 10. Stepping (Louder/Quieter, ⌥→/⌥←) must step on until the read-back level moves, as `VolumeKey.press` does. |
| e | Notifications | ✅ The default-input listener fires on a change, and the gain and mute listeners (input scope) fire too, **several times per change** (default input 2×, mute 2×, gain 4×). Refreshes must stay idempotent and assign only on a real change (as `CoreAudioDeviceVolume.refresh` already does). |
| f | Microphone permission / orange dot | ✅ **None from ArloAudioRouter.** No prompt. The orange dot appeared only while System Settings ▸ Sound was open (its own input level meter). |
| g | Bluetooth mic (hands-free mode) | Not tested (no Bluetooth headset at hand). Known macOS behaviour: using a Bluetooth headset's mic lowers its playback quality; the plan keeps the tooltip note. |

## Decisions for 12.2–12.3
- Same properties as outputs, input scope: `VirtualMainVolume` for gain, `kAudioDevicePropertyMute` for mute. So
  `CoreAudioDeviceVolume` only needs a scope.
- **No "soft mute"** for now: both mics have a real mute. A device without one shows no mute button, and Toggle
  Microphone Mute says it can't (like outputs without a volume control). Revisit if a real device lacks mute.
- Changes made in System Settings weren't logged separately in this run, but they go through the same HAL properties
  and listeners as the output volume (verified in phase 10).

# Spike notes: Chrome tabs (phase 13.1, 2026-12-22)

Setup: the spike extension in `chrome-extension/` (unpacked), logging in its service worker's console. Round 1: YouTube
(single video), Twitch (channel page), Google Search (video previews in the results).

| Site | Metadata | Position from | Duration | Previous/next | Notes |
|---|---|---|---|---|---|
| YouTube, single video | ✅ read **directly** by the content script (the hook saw it too) | element | ✅ 2:18 | none offered (single video) | pause/play/seek-while-paused each sent once |
| Twitch, recording of an old stream | ✅ directly, but only **after** playback started (first sessions use the page title) | element | ✅ 81:46 (a recording, so correct) | ? | `audible` flapped on/off while playing |
| Google Search | none | element | 0:03–0:04 | — | short **preview videos** showed up as "playing" sessions |
| YouTube, playlist (rounds 2–3) | ✅ directly | element; **no `setPositionState`** | ✅; seekable 0 – duration | ✅ **through the hook**: `next`/`previous` → `{ok: true, via: "handler"}`, the track changes | play/pause ✅ both through the element and the page's handler; seek to 1:00 through the `seekto` handler ✅ |
| YouTube embedded in Google Search (round 4) | ✅ directly, **inside the iframe** (frame 31185, not 0) | element | ✅ | none (single video) | the session comes from the embed's own frame; again on YouTube Help (frame 31257): play, pause and a seek while paused all came through; `playPause` through the handler sent to frame 31257 ✅ |
| Twitch, **live** (round 4) | ✅ directly (channel avatar as artwork, https png) | element, stays 0:00 | ✅ **Infinity → `isLive: true`**; seekable 0 – 2³⁰ s (an MSE placeholder, meaningless) | none; no handlers at all (`playbackState: "none"`), so play/pause goes to the element | autoplays **muted**: kept (it has metadata) with `muted: true` |
| YouTube Music (round 5) | ✅ directly; album and bigger artwork arrive ~1 s after the title | element; **also calls `setPositionState`** every ~20 s | ✅ | ✅ actions offered | each `setPositionState` was sent as a change (its length jitters 3:01 ↔ 3:00): fixed, no longer compared |
| Spotify Web (round 5) | ✅ directly (title, artists, album, 3 artwork sizes) | ❌ **wrong element**: a muted 0:07 looping video (very likely the Canvas loop), `audioBytes: 0` | ❌ 0:07 | actions: previoustrack nexttrack play pause (**no `seekto`**) | the music plays from an element that isn't in the page (or Web Audio): neither found nor heard. Play/pause state follows the Canvas loop, not the music |

**Answers so far**
1. **Q1 yes:** the isolated world sees the page's `navigator.mediaSession.metadata` itself. The hook is still needed
   for the page's handlers (previous/next) and `setPositionState`.
6. **Messages:** only on real changes (play, pause, seek, metadata arriving); none during steady playback.

2. **Q2 yes on YouTube:** the wrapped `nexttrack`/`previoustrack` handlers work.

5. **Q5 partly:** an embedded player's session comes from its own frame (its own content script reads its own
   Media Session). A tab can have several frames with sessions, so 13.2 should send **one session per tab**,
   chosen in the service worker (playing and unmuted first). Commands reach an embed: `send()` went to frame 31257 (the frame the session came from) and play/pause through the embed's own handler worked ✅.
6. **Q6 yes:** steady playback ≈ 0 messages (Twitch live: 1 message in 1.1 min); bursts only on play/pause/seek/track
   change.
- **Live:** Twitch live has `duration` Infinity, so `isLive` works as built. Its seekable end is 2³⁰ s, so the
  seekable range is no live signal (not needed). Recordings (Twitch VOD, round 1) have a real duration.
- **Muted sessions:** Twitch autoplays muted. Show them marked muted, or leave them out until unmuted? Decide in 13.4.

- **SoundCloud:** skipped (user's choice).
- **Spotify Web's audio element is invisible** to the content script: not in the page (`new Audio()` or a detached
  element), so `querySelectorAll` misses it, and its events never reach the document. Possible fix: page-hook.ts wraps
  `HTMLMediaElement.prototype.play`, which sees every element that starts playing, attached or not, and reports
  detached ones in its snapshot. **Fixed in 13.3 this way** (verified 2026-12-22): Spotify Web now shows the song's position and
  length, and seeking works on the real audio element. A paused song also beats the muted Canvas loop now.

4. **Q4:** artwork arrives as **https URLs with sizes**: Spotify Web gives `i.scdn.co` images at 640×640, 300×300 and
   64×64 (no `type`); Twitch a 150×150 png. Nothing `blob:`/`data:` so far. The helper should pick the smallest size
   that is at least the cover's pixel size (64 pt × 2 = 128 px → 300×300), and download it like Spotify's.
   Spotify's picked video lasts 7.999999 s: an 8-second loop, which fits the Canvas guess.

**YouTube track changes (round 2)**
- YouTube **drops `nexttrack`/`previoustrack` for about a second** at each new track (actions: play pause seek…), then
  sets them again. The panel's ⏮/⏭ would blink. For 13.2: send only after ~0.5 s without changes, or keep the
  buttons while the tab is the same.
- One track change = 3–4 messages: the old track again with the new URL (the address changes first), the new track
  without next/previous, a repeat, then with next/previous. Round 3 named the repeat: `{changed: frame}`, YouTube
  adds `&index=…` to the address a moment later. The frame URL is no longer compared (only top frame or not).
- `webkitAudioDecodedByteCount` is **0 at the start of every track** and grows after a moment: it can't tell a silent
  video at the start, so it's no filter.

**Found and changed after round 1**
- Muted preview videos (search results, feeds): Chrome only lets a page autoplay **muted**, and a real player sets
  metadata. So a muted element without metadata makes no session now; with metadata it's kept, with `muted: true`.
- The session carries `muted`. The log line now also shows actions, position state, seekable range and Chrome's
  decoded audio bytes (`webkitAudioDecodedByteCount`), to tell silent videos and live streams apart.

**Open:** Q2 (previous/next through the hook), Q3 per site (`setPositionState`), Q4 artwork form, Q5 embedded players,
Q7 side effects. YouTube Music, SoundCloud, Spotify Web, a YouTube playlist, an embed, two tabs at once, and a real
Twitch **live** stream (is its duration Infinity, or must live be told by the seekable range?).

**Trap:** after the extension is reloaded, tabs that were already open keep orphaned content scripts. Commands to
them fail with "Receiving end does not exist", and their sessions no longer arrive. Reload the tab. (13.2 could inject
into open tabs on install with `chrome.scripting`, but a late page hook misses handlers the page already set.)
