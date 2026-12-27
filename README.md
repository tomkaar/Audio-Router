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
macOS has no setting for this. Arlowe Audio Router adds one, with a small menu bar app that does the routing and
optional extensions for Raycast and Chrome. Requires macOS 26 or later.

[Website](https://arlowe.app) · [Docs](https://arlowe.app/docs) · [Quick Start](https://arlowe.app/docs/quick-start) · [Permissions and Privacy](https://arlowe.app/docs/permissions) · [Download](https://arlowe.app/#download)

## Features

- **Fine-tune every app.** Independent volume and mute controls, on one or several devices at once.
- **Your keys. Your device.** Choose what your Mac's volume keys control, with an on-screen overlay.
- **Set it and forget it.** Routing preferences come back when your devices reconnect.
- **Stay in control.** Spotify and Apple Music in the menu bar, with play, pause, skip and a progress bar. Podcasts,
  Safari and other apps too, [if you turn that on](https://arlowe.app/docs/system-players).
- **Less clutter. More control.** Hide audio devices you never use.
- **Browser tabs too.** See what YouTube, Spotify Web, Twitch and other tabs play, with the [Chrome extension](https://arlowe.app/docs/extensions/browser).
- **A command for the terminal.** `arlowe apps route Spotify EarPods`, with Tab completion and `--json`. [The `arlowe` command](https://arlowe.app/docs/cli).

<img src="web/public/screenshots/panel.png" alt="Arlowe Audio Router's menu bar panel: Spotify and a Chrome tab playing, output and input devices with level sliders, and the routed apps Music and Spotify with their device, level and status" width="341">

## Extensions

Both are optional: the app does the routing on its own.

<table>
<tr>
<td width="50%" valign="top">

<h3><img src="assets/raycast.svg" alt="" width="24" align="absmiddle">&nbsp; All your audio. A keystroke away.</h3>

Switch audio devices, adjust volume and manage your app routing without leaving your keyboard. Commands and widgets put it all in Raycast.

<a href="https://arlowe.app/docs/extensions/raycast"><b>Using Raycast →</b></a>

<img src="web/public/screenshots/raycast-widgets.png" alt="The three Arlowe Audio Router widgets in Raycast's root search: device volume rings, routed apps with their status, and the system volume above the Active Audio Device, Route App Audio and Reset Audio Device commands">

</td>
<td width="50%" valign="top">

<h3><img src="assets/browser.svg" alt="" width="24" align="absmiddle">&nbsp; Every tab. Right in your menu bar.</h3>

See what YouTube, Spotify Web, Twitch and other tabs are playing, and play, pause or skip them from the panel. Click a cover to jump to its tab.

<a href="https://arlowe.app/docs/extensions/browser"><b>Browser Tabs →</b></a>

<img src="web/public/screenshots/browser-tabs.png" alt="The panel's Google Chrome section: a YouTube video playing in a Chrome tab, with its cover, title, playback buttons and progress">

</td>
</tr>
</table>

## Permissions

Arlowe Audio Router asks for up to three macOS permissions, each when it's first needed. While one is missing, the
panel shows a notice with a button.

| Permission | Needed for | Asked for |
|---|---|---|
| **System Audio Recording** | Routing any app | When Arlowe Audio Router starts |
| **Accessibility** | Letting the volume keys control a device you choose | The first time you pick that device |
| **Automation** (Spotify, Music) | Showing and controlling what they play, in the panel | The first time the panel opens while that app is running, once per app |

[System players](https://arlowe.app/docs/permissions#system-players), like Podcasts and Safari, need no macOS permission.
They're off by default, and Arlowe Audio Router asks before turning them on.

**Nothing leaves your Mac**, except cover art downloaded over `https` (for Spotify and browser tabs) and a once-a-day
check against GitHub's public API for a newer release. No microphone, camera, contacts or access to your files.
Routed audio is copied straight to the output device; nothing is recorded, saved or analysed.

Full detail — what each permission is for, where to allow it, and what Arlowe Audio Router never needs — is in
[Permissions and Privacy](https://arlowe.app/docs/permissions).
