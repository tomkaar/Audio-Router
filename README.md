# <img src="assets/icon.svg" alt="" width="48" align="absmiddle"> Arlowe Audio Router

<div>
  <img src="https://img.shields.io/github/v/release/tomkaar/Audio-Router?style=flat-square" alt="Release">
  <img src="https://img.shields.io/github/downloads/tomkaar/Audio-Router/total?style=flat-square" alt="Downloads">
  <img src="https://img.shields.io/github/license/tomkaar/Audio-Router?style=flat-square" alt="License">
  <br>
  <img src="https://img.shields.io/github/actions/workflow/status/tomkaar/Audio-Router/release.yml?style=flat-square" alt="Build">
  <img src="https://img.shields.io/github/actions/workflow/status/tomkaar/Audio-Router/tests.yml?branch=main&label=tests&style=flat-square" alt="Tests">
  <img src="https://img.shields.io/github/check-suites/tomkaar/Audio-Router/main?style=flat-square" alt="Check Suites">
  <br>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?style=flat-square&logo=apple" alt="macOS">
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <br>
  <img src="https://img.shields.io/badge/Raycast-extension-FF6363?style=flat-square&logo=raycast&logoColor=white" alt="Raycast">
  <img src="https://img.shields.io/badge/Chrome-extension-4285F4?style=flat-square&logo=googlechrome&logoColor=white" alt="Chrome extension">
  <p>&nbsp;</p>
</div>

Per-app audio output for macOS: Music in the EarPods while Safari plays on the speakers, each app at its own volume.
macOS has no setting for this. Arlowe Audio Router adds one, with a small menu bar app that does the routing and a Raycast
extension to control it.

- [What it does](#what-it-does)
- [Requirements](#requirements)
- [Permissions](#permissions)
- [What's in this repository](#whats-in-this-repository)
- [Documentation](#documentation)

## What it does

- **Route any app to any output device**, or to several at once, each with its own volume and mute. Apps you don't
  route are never touched.
- **Remembers your choices.** Rules are saved and come back after quitting, unplugging and restarting. Unplug a
  device and its apps fall back to the default output; plug it back in and they return.
- **Volume keys for the device you choose.** Make the volume keys (F10/F11/F12) control, say, your headphones instead
  of the system output, with an on-screen volume overlay.
- **Volume per device** from the menu bar panel or Raycast, and a way to hide devices you never use (a monitor's
  audio, say).
- **A small player for Spotify and Music** at the top of the menu bar panel: cover art, title and artist, previous,
  play/pause and next, and a progress bar you can click or drag to jump within the track.
- **Browser tabs too**, with Arlowe Audio Router's [browser extension](#extensions).
- **A command for the terminal**, `arlowe`, inside the app: `arlowe apps route Spotify EarPods`,
  `arlowe devices default "AirPods Pro"`, with Tab completion of your apps and devices and `--json` for scripts.
  Install it from the panel's ⋯ menu. [The `arlowe` command](https://arlowe.example/docs/terminal)

**The menu bar panel.** What Spotify, Music and browser tabs are playing, each output and input device with its own
level, the device the volume keys control, and every routed app with its level on each device it plays on.

<img src="web/public/screenshots/panel.png" alt="Arlowe Audio Router's menu bar panel: Spotify and a Chrome tab playing, output and input devices with level sliders, and the routed apps Music and Spotify with their device, level and status" width="341">

### Extensions

Both are optional: the app does the routing on its own. Click one to read more.

<details>
<summary><img src="assets/raycast.svg" alt="" width="24" align="absmiddle">&nbsp; <b>Raycast Extension</b>: route apps, pick the volume keys' device, and widgets</summary>
<br>

Three commands and three widgets for Raycast. It needs **Raycast** and **Node 23.6 or later**, and runs in Raycast's
development mode: it isn't in the Raycast Store. [Using Raycast](https://arlowe.example/docs/raycast) ·
[`raycast-extension/`](raycast-extension/)

**Widgets.** Output Levels, Routed Apps and Audio Overview, in Raycast's root search.

<img src="web/public/screenshots/raycast-widgets.png" alt="The three Arlowe Audio Router widgets in Raycast's root search: device volume rings, routed apps with their status, and 1 of 2 routes active" width="751">

**Route App Audio.** The system volume, and each routed app with its device, level and status. Its actions route,
set the level, and mute.

<img src="web/public/screenshots/raycast-rules.png" alt="Raycast's Route App Audio command: the system volume, the saved rules for Music and Spotify, and the actions Route to…, Volume…, Louder, Quieter, Mute and Remove Rule" width="751">

**Route to…** sends an app to a fixed device, or to the system default, following it when it changes.

<img src="web/public/screenshots/raycast-route-to.png" alt="Raycast's Route to… list for Spotify: System Default (Follows Changes), EarPods (selected) and MacBook Pro Speakers (Current Default)" width="751">

**Active Audio Device.** Pick the device the volume keys control, change any device's volume, and rename or hide
devices. **Reset Audio Device** hands the volume keys back to macOS.

<img src="web/public/screenshots/raycast-output-devices.png" alt="Raycast's Active Audio Device command: output devices with volume bars, and the actions Set as Active Audio Device, Hide Device, Rename…, Louder and Quieter" width="751">

**Settings.** The volume overlay's settings, with the extension's widgets and commands.

<img src="web/public/screenshots/raycast-settings.png" alt="Raycast Settings for the Arlowe Audio Router extension: Volume Overlay on, position Top Right, the three widgets and the three commands" width="640">

</details>

<br />

<details>
<summary><img src="assets/browser.svg" alt="" width="24" align="absmiddle">&nbsp; <b>Browser Extension</b>: what your tabs play, in the menu bar panel</summary>
<br>

What YouTube, YouTube Music, Spotify Web, Twitch and other sites play, in a section of its own per browser, with the
same controls as Spotify and Music: previous, play/pause, next, and a progress bar to jump within the track. Click a
tab's cover to bring it to the front.

<img src="web/public/screenshots/browser-tabs.png" alt="The Google Chrome section of the menu bar panel: a YouTube video playing, with its cover, title, artist, playback buttons and progress bar" width="341">

- **Chrome and the browsers built on it:** Edge, Brave, Arc, Vivaldi, Chromium, Chrome Beta and Canary, each with
  its own section in the panel. Tested in Chrome; the others use the same extension.
- **Loaded unpacked** (it isn't in the Chrome Web Store), from a release's zip, or built yourself with **Node 23.6 or
  later**.
- **Optional.** Without it, nothing changes: there's simply no browser section in the panel.

**What it can see and send.** It isn't a macOS permission: Chrome shows what the extension may do when you load it.

- **Chrome says it can "read and change all your data on all websites".** It has to, to find what a page plays: the
  extension looks at every page's `<video>` and `<audio>` and at what the page tells Chrome's own media controls
  (title, artist, cover art, ⏮ ⏭). Besides those it reads only the page's title (shown when the page names no
  track). It changes nothing but the playback, and only when you press a button.
- **Only tabs that are playing or paused are sent**: title, artist, album, the cover art's web address, position,
  length, whether the tab is muted, and the tab's address. Nothing about other tabs, your history or what you type.
- **Nothing leaves the Mac.** The extension talks only to Arlowe Audio Router, through Chrome's *native messaging*: Chrome
  starts Arlowe Audio Router's own program and passes messages to it, and that program hands them to Arlowe Audio Router over its
  local socket. Arlowe Audio Router keeps them in memory and drops them when the tab or browser closes.
- **The cover art is downloaded** from the address the page gave (only `https` ones), like Spotify's.
- **One file per browser.** Arlowe Audio Router registers its program with each browser that's installed by writing
  one file at launch, in the browser's own folder (Chrome's:
  `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.tommyk.arloweaudiorouter.json`). The file names the
  extension (by its fixed ID) as the only one allowed to start it.

[Browser Tabs](https://arlowe.example/docs/browser-tabs) · [How it works](https://arlowe.example/docs/how-it-works#browser-tabs) ·
[`chrome-extension/`](chrome-extension/)

</details>

## Requirements

- **macOS 26 or later.** Routing uses CoreAudio process taps that follow an app by bundle ID, new in macOS 26.
- **Xcode 26** with an Apple Development signing identity, to build the app. It isn't notarized or distributed
  prebuilt; a stable signature keeps its permissions across rebuilds.
- **The extensions** have their own requirements (Raycast, a Chrome-based browser, Node), in their sections under
  [Extensions](#extensions).
- **Permissions:** System Audio Recording, Accessibility if you use the volume keys feature, and Automation for
  Spotify and Music to show what they're playing. See below.

## Permissions

Arlowe Audio Router asks for up to three macOS permissions. Each is asked for when it's first needed, and the menu bar panel
shows a notice with a button while one is missing.

| Permission | Needed for | Asked for |
|---|---|---|
| **System Audio Recording** | Routing any app | When Arlowe Audio Router starts |
| **Accessibility** | Letting the volume keys control a device you choose | The first time you pick that device |
| **Automation** (Spotify, Music) | Showing and controlling what they play, in the panel | The first time the panel opens while that app is running, once per app |

Click one to read what each is for, what Arlowe Audio Router does with it, and where to allow it.

<details>
<summary><b>System Audio Recording</b>: needed to route any app</summary>
<br>

To play an app on a different device, Arlowe Audio Router has to take the app's audio before macOS sends it to the default
output. macOS treats that as recording another app's audio, so it needs this permission, the same one screen
recorders use to record system sound. Without it, Arlowe Audio Router can't route anything; apps keep playing as usual.

- **Only the apps you route** are captured. Every other app is left alone.
- **Nothing is recorded or kept.** The audio is copied straight to the output device as it plays, and never saved,
  analysed or sent anywhere.
- The **purple dot** in the menu bar while an app is routed is macOS showing that audio is being captured. It's
  expected while routing.

Allow it in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording ▸ *System Audio Recording Only*.

</details>

<details>
<summary><b>Accessibility</b> (optional): the volume keys, for a device you choose</summary>
<br>

Only needed if you choose a device for the volume keys (F10/F11/F12) in Raycast's *Active Audio Device* or the
panel's ⌨ menu. macOS sends those keys to the system's default output. To make them change another device instead,
Arlowe Audio Router has to catch them before macOS does, which needs Accessibility.

- **Only the volume and mute keys.** Arlowe Audio Router listens only for the special events media keys send, never for
  ordinary key presses, so it can't see what you type.
- **Only while a device is chosen.** Pick *System Default* (or run *Reset Audio Device*) and Arlowe Audio Router stops
  listening; the keys are macOS's again.
- Not granted? Everything else works; the volume keys just keep changing the default output.

Allow it in System Settings ▸ Privacy & Security ▸ Accessibility.

</details>

<details>
<summary><b>Automation: Spotify and Music</b> (optional): what they play, in the panel</summary>
<br>

The panel's *Currently Playing* section shows what Spotify and Music are playing, with previous, play/pause and next
buttons and a progress bar you can click or drag. macOS has no way for one app to read what another is playing, so
Arlowe Audio Router asks each player over AppleScript. macOS calls that controlling another app, and asks once per app:
*"Arlowe Audio Router" wants access to control "Spotify"*.

- **Only what's playing and the playback controls.** Arlowe Audio Router reads the track, artist, album, cover art and
  position, and uses play/pause, previous, next and seek. Nothing else in the app: not your library or playlists.
- **Only while the panel is open, and only apps that are running.** Arlowe Audio Router asks once a second while the panel
  is open and not at all while it's closed. It never asks an app that isn't running, so it never launches one.
- **Spotify's cover art is downloaded** from Spotify's image server: Spotify gives only a web address for it. Music
  hands over its cover art directly.
- Not granted? Everything else works; that player just isn't shown in the panel.

Allow it in System Settings ▸ Privacy & Security ▸ Automation ▸ Arlowe Audio Router. If you clicked *Don't Allow*, macOS
doesn't ask again: switch the app on there (the panel's notice has a button that opens it).

</details>

<details>
<summary><b>The Chrome extension</b> (optional): not a macOS permission</summary>
<br>

Not a macOS permission: Chrome shows what the extension may do when you load it. What it can see and send is under
[Extensions](#extensions) ▸ *Browser Extension*.

</details>

### Not needed

No microphone, camera, contacts or access to your files. Arlowe Audio Router only writes its own settings
(`settings.json`) and Chrome's file for the extension (above). The Raycast extension, the `arlowe` command, and the
Chrome extension through Arlowe Audio Router's own program, talk to it over a local socket that only your own user account can open.

Arlowe Audio Router goes on the internet for two things only: cover art for Spotify and browser tabs (above), and checking
for updates. Once a day it asks GitHub's public API for the latest release, with no account and nothing about you,
and shows a notice in the panel when there's a newer version. It never downloads or installs anything itself.

*Install Command Line Tool* (in the panel's ⋯ menu) asks for your administrator password once, to put two links
in `/usr/local`: the `arlowe` command and its zsh completion. Nothing else is installed.

*Launch at Login* isn't a permission, but macOS may ask you to approve Arlowe Audio Router in System Settings ▸ General ▸
Login Items the first time you turn it on.

## What's in this repository

| Folder | What |
|---|---|
| [`Arlowe/`](Arlowe/) | **The Arlowe Audio Router app** (Swift 6). Lives in the menu bar, does the routing, and serves a JSON API on a local socket. Its panel has sliders per device and per routed app. Also the **`arlowe` command** ([`Arlowe/CLI/`](Arlowe/CLI/)), built into the app |
| [`raycast-extension/`](raycast-extension/) | **The Arlowe Audio Router Raycast extension.** Commands *Route App Audio*, *Active Audio Device* and *Reset Audio Device*, and widgets *Output Levels*, *Routed Apps* and *Audio Overview* |
| [`chrome-extension/`](chrome-extension/) | **The Arlowe Audio Router Chrome extension** (TypeScript, optional). Tells Arlowe Audio Router what your tabs play, and carries out the panel's buttons |
| [`scripts/install.sh`](scripts/install.sh) | Builds the app and installs it to `/Applications` |
| [`scripts/make-icons.swift`](scripts/make-icons.swift) | Makes the app, Raycast, Chrome and README icons from [`assets/icon-app.svg`](assets/icon-app.svg), and Arlowe's mood icons (menu bar, panel) from [`assets/svg/arlowe-<mood>-black.svg`](assets/svg) |
| [`web/`](web/) | **The website and the documentation** (TanStack Start and Fumadocs), with [`openapi.yaml`](web/openapi.yaml), the socket API's contract. The docs pages are in [`web/content/docs/`](web/content/docs/) |

The app does all the work; the Raycast extension and the `arlowe` command are two ways to control it. Anything that
speaks HTTP over a Unix socket can use the [API](https://arlowe.example/docs/api) too.

## Documentation

The documentation is at **[arlowe.example/docs](https://arlowe.example/docs)**. Its pages are in [`web/content/docs/`](web/content/docs/).

- [Quick Start](https://arlowe.example/docs/quick-start): install the app and route your first app.
- [Guides](https://arlowe.example/docs/routing-an-app): routing, several devices, volumes, the volume keys, devices, what's playing, browser tabs, Raycast, the terminal and scripting.
- [Troubleshooting](https://arlowe.example/docs/troubleshooting): common problems and the logs.
- Reference: [the menu bar panel](https://arlowe.example/docs/menu-bar-panel), [the `arlowe` command](https://arlowe.example/docs/cli), [the socket API](https://arlowe.example/docs/api) (with a playground), [settings.json](https://arlowe.example/docs/settings-json) and [permissions](https://arlowe.example/docs/permissions).
- [How it works](https://arlowe.example/docs/how-it-works) and [building from source](https://arlowe.example/docs/building-from-source).
