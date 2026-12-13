# raycast-audio-poc

Per-app audio output routing on macOS, controlled from Raycast: Music in the EarPods while Safari plays on the
speakers. macOS has no setting for this, so a small helper app does it with CoreAudio process taps.

| Folder | What |
|---|---|
| [`AudioRouter/`](AudioRouter/) | Menu-bar helper app (Swift 6, macOS 26+). Does the routing; serves a JSON API on a Unix socket |
| [`raycast-extension/`](raycast-extension/) | Personal Raycast extension, one command: **Route App Audio** |
| [`scripts/install.sh`](scripts/install.sh) | Builds AudioRouter and installs it to `/Applications` |
| [`docs/api.md`](docs/api.md) | The socket API contract |
| [`docs/spike-notes.md`](docs/spike-notes.md) | Experiments and findings that shaped the design |

## How it works

```
Raycast ── HTTP/JSON over ~/Library/Application Support/AudioRouter/ctl.sock ──▶ AudioRouter (menu bar)
                                                                                     │
           rules.json ◀── RulesStore                                                 │
                                                                                     ▼
   per rule:  process tap (mutes the app) ──▶ private aggregate device ──▶ IOProc copies tap → rule's device
```

For each rule, AudioRouter creates a **process tap** on the app (which takes its audio and mutes it everywhere
else), a private **aggregate device** around the rule's output device, and an **IOProc** that copies the tapped
audio into that device in real time. Apps without a rule are never touched.

- **Bundle-ID taps** (macOS 26): a tap names the app by bundle ID and follows it across quits and relaunches, so a
  rule works before the app is even running.
- **Hybrid taps**: helper processes with the app's own ID prefix (`com.google.Chrome.helper`) are added to that
  bundle tap and remembered in `rules.json`. Shared helpers attributed to the app (Safari's `com.apple.WebKit.GPU`)
  get an extra tap on their exact process.
- **Router**: one place decides which taps should exist from rules, connected devices, running apps and permission,
  compares that with what runs, and starts/stops the difference. Unplug a rule's device and its app falls back to the
  default output; plug it back in and the route returns.
- **Crash-safe**: taps and aggregates are private to the process, so macOS removes them if AudioRouter dies, even
  with `kill -9`, and the apps play normally again.

The source is commented for learning: start at [`AppModel.swift`](AudioRouter/AudioRouter/AppModel.swift), then
[`Router.swift`](AudioRouter/AudioRouter/Routing/Router.swift) and
[`RouteSession.swift`](AudioRouter/AudioRouter/Routing/RouteSession.swift).

## Requirements

- macOS 26 or later (bundle-ID process taps)
- Xcode 26, with an Apple Development signing identity (team set in the project). A stable signature keeps the audio
  permission across rebuilds
- Raycast, Node 23.6 or later (the extension's tests run TypeScript directly)

## Setup

1. **Install the helper**
   ```sh
   scripts/install.sh
   ```
   Builds Release, quits a running AudioRouter cleanly, installs `/Applications/AudioRouter.app` and starts it.
   Rerun it after pulling changes.
2. **Allow System Audio Recording** when macOS asks (or in System Settings ▸ Privacy & Security ▸ Screen & System
   Audio Recording ▸ *System Audio Recording Only*). AudioRouter routes nothing until it's granted. The purple dot in
   the menu bar while routing is the system's recording indicator, as expected for taps.
3. **Launch at Login**: turn it on in AudioRouter's panel (the speaker icon in the menu bar). The panel also has a
   slider per output device, and per device of each routed app (how loud the app is there; saved when you let go).
   Each app's speaker menu adds or removes devices it plays on, or stops routing it, and + next to Routed Apps routes
   an app that's playing (or has played) sound. The keyboard menu next to Output Devices picks the device the volume
   keys control (as Active Audio Device does).
4. **Raycast extension**
   ```sh
   cd raycast-extension
   npm install
   npm run dev
   ```
   This adds **Route App Audio** to Raycast (development mode, rebuilt on every save). Raycast keeps the extension
   after you stop `npm run dev`.

## Use

Open **Route App Audio** in Raycast:

| Section | Shows |
|---|---|
| System | the default output's own volume (the macOS slider) as a bar, with the same volume keys as the apps |
| Permission | only when System Audio Recording isn't granted; ↵ opens the settings |
| Saved Rules | each routed app with its volume, device and status (Active, Waiting for App, Device Missing, No Permission, Error). An app on several devices gets a row per device, marked *Main* and *Also*, each with its own volume and status |
| Playing Now | apps making sound that have no rule |
| Applications | every installed app, while you type |

Actions on every app:

- **↵ Route to ▸** *System Default (Follows Changes)* or a device, as a checklist: ✓ marks every device the app
  plays on. Picking an unticked one adds it, so the app plays there **too**, at the same time, with its own volume;
  picking a ticked one takes it away (the last one going removes the rule). A device pins the app there; the default
  follows whatever you select in System Settings ▸ Sound. To move an app, tick the new device, then untick the old.
- **Volume ▸** 100/75/50/25/10/0 %, **⌥→ Louder** and **⌥← Quieter** (5 % steps), **⌘⇧M Mute/Unmute**.
  Unmuting brings back the volume it had; changing the volume of a muted app unmutes it. Doing either to an app
  without a rule gives it a rule that follows the system default, so it keeps playing where it was.
- An app on several devices has a row per device (*Main*, *Also*): there the volume actions change that device
  only. Each device is its own route: unplugging one leaves the others playing. Bluetooth plays about 0.2 s behind
  wired devices, so mixing them in one room echoes.
- **⌃X Remove Rule**: the app plays normally again (default output, full volume), on every device it was routed to.
- **⌘⇧C Copy Bundle ID**, **⌘R Refresh**. If AudioRouter isn't running, ↵ starts it.

The list updates by itself while it's open (it listens to AudioRouter's event stream, `GET /v1/events`): volume
keys, devices plugged in, apps starting to play and changes from elsewhere show up without ⌘R.

Volume only ever turns an app down (100 % = as the app plays it) and comes on top of the device's own volume.

**Active Audio Device** lists the output devices, the system default first, each with its own volume bar; ↵ makes one the device the volume keys (F10/F11/F12) control
instead of the system default output; **⌥→ Louder** and **⌥← Quieter** change any listed device's own volume in 5 % steps. **Reset Audio Device** (also ⌃X in that list) hands the keys back to macOS.
The choice is saved in rules.json and survives unplugging: while the device is missing, the keys work as usual.
Taking the keys needs **Accessibility** (System Settings ▸ Privacy & Security ▸ Accessibility): AudioRouter asks the
first time you pick a device, and only uses it while one is set. ⌥⇧ + a volume key gives quarter steps, as on macOS.
macOS doesn't show its volume overlay for keys AudioRouter takes, so AudioRouter shows its own (the device's
name and level). In Raycast Settings ▸ Extensions ▸ Audio Router, **Volume Overlay** turns it off or on and **Volume
Overlay Position** puts it top left, top middle or top right (the default). The extension sends them to the helper the
next time a command or widget runs, and the helper saves them in rules.json as
`"settings": { "showVolumeHUD": …, "volumeHUDPosition": … }` (missing = on, top right). The Raycast settings win: a
hand-edit of rules.json is undone at that next run.

**Hide Device** (⌃H in Active Audio Device, or a ring's actions in Output Levels) takes a device you never use, such as
a monitor's DisplayPort audio, out of Active Audio Device, Route to ▸ and Output Levels. It's saved in rules.json
(`hiddenDevices`). **Hidden Devices** at the bottom of Active Audio Device lists them, unplugged ones too, with **Show
Device**. Hiding never breaks anything in use: a rule routed to a hidden device keeps playing there, and a hidden
device that's the default output or the active device stays listed, tagged Hidden.

The **Output Levels** widget (Raycast ▸ Manage Widgets ▸ Audio Router) shows every output device as a ring filled to
its own volume, live, the default first. Clicking a ring mutes or unmutes that device; its actions also have
Louder/Quieter, Volume ▸ and Make Active Audio Device. The **Routed Apps** widget lists the routed apps, playing ones
first: each app's icon (its name on hover) with its devices and status; clicking one opens Route App Audio, and Stop Routing is in its actions. The **Audio Overview** widget shows
three numbers: the system volume (click to mute or unmute; Louder/Quieter in its actions), how many apps are routed,
and how many of their routes (one app on one device) are playing. A new development widget may only show up in Manage Widgets
after resetting the extension's settings in Raycast.

AudioRouter's menu shows the same rules with their taps, the output devices (with UIDs), what's playing, the API
status and Launch at Login.

### rules.json

Rules live in `~/Library/Application Support/AudioRouter/rules.json` and can be edited by hand (relaunch
AudioRouter afterwards; it reads the file at startup):

```json
{
  "version" : 1,
  "rules" : [
    { "bundleID" : "com.apple.Music", "appName" : "Music", "deviceUID" : "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "volume" : 0.5 },
    { "bundleID" : "com.apple.Safari", "appName" : "Safari", "followsSystemDefault" : true, "volume" : 0.4, "muted" : true }
  ],
  "activeAudioDevice" : { "deviceUID" : "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "deviceName" : "EarPods" }
}
```

Each rule has either a `deviceUID` or `"followsSystemDefault": true`. `volume` is 0…1 and optional (default 1);
`muted` is optional (default false).
Device UIDs are in AudioRouter's menu (Output Devices ▸ device ▸ Copy UID) or in `GET /v1/state`.
`helperBundleIDs` is filled in automatically. `activeAudioDevice` is optional: the device the volume keys control
instead of the default output (set it from Raycast's Active Audio Device command). A file that can't be read is moved to `rules.corrupt.json` and
AudioRouter starts with no rules.

### API

Anything that can speak HTTP over a Unix socket can control AudioRouter:

```sh
S=~/Library/Application\ Support/AudioRouter/ctl.sock
curl -s --unix-socket "$S" http://localhost/v1/state
curl -s --unix-socket "$S" -X PUT -d '{"deviceUID":"BuiltInSpeakerDevice"}' http://localhost/v1/rules/com.apple.Music
curl -s --unix-socket "$S" -X PUT -d '{"volume":0.3}' http://localhost/v1/rules/com.apple.Music
curl -s --unix-socket "$S" -X PUT -d '{"volume":0.5}' http://localhost/v1/rules/com.apple.Music/destinations/default   # also on the default output
curl -s --unix-socket "$S" -X DELETE http://localhost/v1/rules/com.apple.Music
curl -s --unix-socket "$S" -X PUT -d '{"muted":true}' http://localhost/v1/devices/BuiltInSpeakerDevice/volume   # any device's own level
curl -s --unix-socket "$S" -X PUT -d '{"deviceUID":"BuiltInSpeakerDevice"}' http://localhost/v1/active-device
curl -s --unix-socket "$S" -X DELETE http://localhost/v1/active-device
```

Full contract: [`docs/api.md`](docs/api.md).

## Troubleshooting

### Logs

Everything AudioRouter does is in the unified log:

```sh
log stream --level info --predicate 'subsystem == "com.tommyk.AudioRouter"'
log show --last 1h --info --predicate 'subsystem == "com.tommyk.AudioRouter" AND category == "routing"'
```

| Category | What |
|---|---|
| `app` | startup, shutdown, Launch at Login |
| `api` | every request with status and time: `PUT /v1/rules/com.apple.Music → 200 (2ms)` |
| `permission` | System Audio Recording status changes |
| `devices` | output devices connected/disconnected, default output |
| `processes` | apps starting/stopping playback (`Playing: Safari via com.apple.WebKit.GPU`) |
| `rules` | rules.json loaded, rules saved/removed |
| `routing` | routes started/stopped, learned helpers, tap errors |

### Common problems

| Symptom | Cause and fix |
|---|---|
| Raycast: "AudioRouter isn't running" | Press ↵ to start it, or run `scripts/install.sh` if it isn't installed |
| Rules show **No Permission** | Allow AudioRouter under System Audio Recording (see Setup). Noticed within ~5 s |
| Permission is stuck or the prompt never comes | Remove AudioRouter from the list in System Settings (–), or reset it with `tccutil reset AudioCapture com.tommyk.AudioRouter` (the service behind `kTCCServiceAudioCapture`; untested here), then relaunch AudioRouter to get the prompt again |
| Menu says `API: Another AudioRouter is already serving …` | Two copies are running (e.g. Xcode's and the installed one). Quit one |
| A rule shows **Device Missing** | The device isn't connected; the app plays on the default output until it is |
| A rule shows **Error** | Hover the tag in Raycast or open the rule in the menu for the reason; check the `routing` log. Retried on the next change of rules, devices, apps or permission |
| Chrome or a browser tab isn't routed | The audio comes from a helper process. Play something once while routed: the helper is learned and the tap rebuilt (`Learned helpers for …` in the log) |
| Menu says "Running from a build folder" | Launch at Login would point at that build. Install with `scripts/install.sh` and use the installed copy |
| Leftover devices in Audio MIDI Setup | Shouldn't happen (all private); AudioRouter removes any public `AudioRouter-*` aggregate at launch |

## Development

```sh
# Helper: build and unit tests (131 tests; no real taps, the Router runs against a fake backend)
cd AudioRouter && xcodebuild test -scheme AudioRouter -destination 'platform=macOS' -derivedDataPath build

# Extension: API client tests against a fake helper, lint, build
cd raycast-extension && npm test && npm run lint && npm run build
```

Running AudioRouter from Xcode (⌘R) while the installed copy runs: quit the installed one first, the second copy
can't open the API socket.

## Limitations

- Personal tool: Raycast development mode, not in the Store; AudioRouter is signed for development, not notarized.
- Relies on two private macOS functions (TCC permission check, responsible-process lookup). If a future macOS removes
  them, permission shows as `unknown` and Safari's helper can't be attributed.
- Bluetooth output works (tested with Sony WH-1000XM6; drift compensation is off for Bluetooth, as it causes crackle there).
- A rule in **Error** is retried on the next change, not on a timer.
- Switching a rule's device, or changing the default under a default-following rule, rebuilds its tap: a gap of a
  few milliseconds, no crossfade. Volume changes never rebuild.
- While a rule is inactive (device missing, no permission) its app plays untapped, so at full volume.
