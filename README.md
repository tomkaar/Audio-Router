# <img src="assets/icon-app.png" alt="" width="48" align="middle"> AudioRouter

Per-app audio output for macOS: Music in the EarPods while Safari plays on the speakers, each app at its own volume.
macOS has no setting for this. AudioRouter adds one, with a small menu bar app that does the routing and a Raycast
extension to control it.

## What it does

- **Route any app to any output device**, or to several at once, each with its own volume and mute. Apps you don't
  route are never touched.
- **Remembers your choices.** Rules are saved and come back after quitting, unplugging and restarting. Unplug a
  device and its apps fall back to the default output; plug it back in and they return.
- **Volume keys for the device you choose.** Make the volume keys (F10/F11/F12) control, say, your headphones instead
  of the system output, with an on-screen volume overlay.
- **Volume per device** from the menu bar panel or Raycast, and a way to hide devices you never use (a monitor's
  audio, say).

**The menu bar panel.** Each output device with its own volume, the device the volume keys control, and every routed
app with its level on each device it plays on.

<img src="docs/audio-router-menu.png" alt="AudioRouter's menu bar panel: output devices with volume sliders, and routed apps (Music, Safari, Spotify) with a slider per device and their status" width="346">

**Raycast widgets.** Output Levels, Routed Apps and Audio Overview, in Raycast's root search.

<img src="docs/audio-router-widgets.png" alt="The three Audio Router widgets in Raycast's root search: device volume rings, routed apps with their status, and 3 of 5 routes active" width="774">

**Raycast: Route App Audio.** The system volume, and each routed app with its device, level and status. Music plays on
two devices at once.

<img src="docs/audio-router-raycast-rules.png" alt="Raycast's Route App Audio command listing the system volume and the saved rules for Music, Safari and Spotify" width="758">

**Raycast: Active Audio Device.** Pick the device the volume keys control, change any device's volume, and hide
devices you never use.

<img src="docs/audio-router-raycast-output-devices.png" alt="Raycast's Active Audio Device command: output devices with volume bars, a hidden LG monitor, and the actions Set as Active Audio Device, Hide Device, Louder, Quieter and Reset Audio Device" width="764">

**Raycast settings.** The volume overlay's settings, with the extension's widgets and commands.

<img src="docs/audio-router-raycacst-settings.png" alt="Raycast Settings for the Audio Router extension: Volume Overlay on, position Top Right, the three widgets and the three commands" width="450">

## What's in this repository

| Folder | What |
|---|---|
| [`AudioRouter/`](AudioRouter/) | **The AudioRouter app** (Swift 6). Lives in the menu bar, does the routing, and serves a JSON API on a local socket. Its panel has sliders per device and per routed app |
| [`raycast-extension/`](raycast-extension/) | **The Audio Router Raycast extension.** Commands *Route App Audio*, *Active Audio Device* and *Reset Audio Device*, and widgets *Output Levels*, *Routed Apps* and *Audio Overview* |
| [`scripts/install.sh`](scripts/install.sh) | Builds the app and installs it to `/Applications` |
| [`docs/`](docs/) | Setup, usage, how it works, the API, troubleshooting and development |

The app does all the work; the extension is one way to control it. Anything that speaks HTTP over a Unix socket can
use the [API](docs/api.md) too.

## Requirements

- **macOS 26 or later.** Routing uses CoreAudio process taps that follow an app by bundle ID, new in macOS 26.
- **Xcode 26** with an Apple Development signing identity, to build the app. It isn't notarized or distributed
  prebuilt; a stable signature keeps its permissions across rebuilds.
- **Raycast**, and **Node 23.6 or later** for the extension (it runs in Raycast's development mode; it isn't in the
  Raycast Store).
- **Permissions**, asked for on first use:
  - *System Audio Recording*, to route apps.
  - *Accessibility*, only if you let AudioRouter take the volume keys.

## Documentation

- [Setup](docs/setup.md): build and install the app and the extension.
- [Using AudioRouter](docs/usage.md): the menu bar panel, the Raycast commands and widgets, settings, hidden devices.
- [rules.json](docs/rules-json.md): where your rules are saved, and how to edit them by hand.
- [How it works](docs/how-it-works.md): process taps, the router, and the limitations.
- [API](docs/api.md): the socket API the extension uses, for scripts and other clients.
- [Troubleshooting](docs/troubleshooting.md): logs and common problems.
- [Development](docs/development.md): building, testing and running from Xcode.
- [Spike notes](docs/spike-notes.md): the experiments and findings behind the design.
