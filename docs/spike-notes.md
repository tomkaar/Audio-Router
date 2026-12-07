# Spike notes: bundle-ID process taps (steps 1.4–1.5)

Setup: macOS 26.5.1, MacBook Pro Speakers (built-in) + EarPods (USB, 44.1 kHz). Tap = `CATapDescription(stereoMixdownOfProcesses: [])`
with `bundleIDs = [id]`, `isProcessRestoreEnabled = true`, `.mutedWhenTapped`, private. Aggregate = output device (clock) + tap,
stacked, tap auto-start.

| # | Experiment | Result |
|---|---|---|
| a | Music → EarPods: audio moves, speakers silent | **Tap delivers audio** (peak ≈ 0.71, callbacks steady). Audible confirmation: _pending_ |
| b | Quit and relaunch Music while routed: does the route restore itself? | _pending_ |
| c | Create the route before Music is running | _pending_ |
| d | Safari / WebKit WebContent / Chrome / Chrome Helper | _pending_ |
| e | IOProc buffer layout | EarPods: **1 input buffer (the tap, 2 ch)**, 1 output buffer (2 ch), 512 frames/cycle, ~86 cycles/s → 44.1 kHz. The EarPods' mic stream is **not** among the inputs. |
| f | Mic indicator when routing to EarPods | _pending_ |
| g | Permission denied: error or silence? | _pending_ |

## Observations
- 2026-12-07: `kAudioTapPropertyFormat` read failed silently (`try?`) on the first run → now logged as an error, to investigate.
- Callback math: Δcallbacks ≈ 172 per 2 s; 172/2 × 512 = 44,032 ≈ 44.1 kHz.
