# How it works

```
Raycast ── HTTP/JSON over ~/Library/Application Support/AudioRouter/ctl.sock ──▶ AudioRouter (menu bar)
                                                                                     │
        settings.json ◀── RulesStore                                                 │
                                                                                     ▼
   per rule:  process tap (mutes the app) ──▶ private aggregate device ──▶ IOProc copies tap → rule's device
```

For each device a routed app plays on, AudioRouter creates:

1. a **process tap** on the app, which takes its audio and mutes it everywhere else;
2. a private **aggregate device** around the output device;
3. an **IOProc** that copies the tapped audio into that device in real time, at the app's volume there.

Apps without a rule are never touched.

- **Bundle-ID taps** (macOS 26): a tap names the app by bundle ID and follows it across quits and relaunches, so a
  rule works before the app is even running.
- **Hybrid taps**: helper processes with the app's own ID prefix (`com.google.Chrome.helper`) are added to that
  bundle tap and remembered in `settings.json`. Shared helpers attributed to the app (Safari's `com.apple.WebKit.GPU`)
  get an extra tap on their exact process.
- **Several devices per app**: each device is its own independent route, so unplugging one leaves the others playing.
- **Router**: one place decides which taps should exist from the rules, connected devices, running apps and
  permission, compares that with what runs, and starts or stops the difference. Unplug a rule's device and its app
  falls back to the default output; plug it back in and the route returns.
- **Volume** changes ramp the running route's level; they never rebuild the tap.
- **Crash-safe**: taps and aggregates are private to the process, so macOS removes them if AudioRouter dies, even
  with `kill -9`, and the apps play normally again.
- **Volume keys**: while a device is set to take them, an event tap catches F10/F11/F12 (with Accessibility) and
  changes that device instead of the default output.
- **Live updates**: clients subscribe to `GET /v1/events` and get the whole state again after every change.

The source is commented for learning: start at
[`AppModel.swift`](../AudioRouter/AudioRouter/AppModel.swift), then
[`Router.swift`](../AudioRouter/AudioRouter/Routing/Router.swift) and
[`RouteSession.swift`](../AudioRouter/AudioRouter/Routing/RouteSession.swift). The experiments behind the design are in
the [spike notes](spike-notes.md).

## Limitations

- A personal tool: the Raycast extension runs in development mode (it isn't in the Store), and the app is signed for
  development, not notarized.
- Relies on two private macOS functions (TCC permission check, responsible-process lookup). If a future macOS removes
  them, permission shows as `unknown` and Safari's helper can't be attributed.
- Bluetooth output works (tested with Sony WH-1000XM6; drift compensation is off for Bluetooth, as it causes crackle
  there). It plays about 0.2 s behind wired devices, so one app on both in one room echoes.
- A rule in **Error** is retried on the next change, not on a timer.
- Switching a rule's device, or changing the default under a default-following rule, rebuilds its tap: a gap of a
  few milliseconds, no crossfade.
- While a rule is inactive (device missing, no permission) its app plays untapped, so at full volume.
