# Using Arlowe Audio Router

Arlowe Audio Router is controlled from its menu bar panel or from the Arlowe Audio Router Raycast extension. Both show the same
state, live: a change in one shows up in the other at once. The terminal has the [`arlowe` command](cli.md) too.

## Menu bar panel

Click the Arlowe Audio Router icon in the menu bar, a line splitting into two arrows.

| Part | What it does |
|---|---|
| Update notice | At the very top, in blue, when a newer Arlowe Audio Router is on GitHub: **Download…** opens the release page, **Skip This Version** hides it until an even newer one, or until you pick **Check for Updates Now** in ⋯ |
| **Currently Playing** | Only while Spotify or Music is playing or paused: a player for each, playing ones first. Cover art with the app's icon on its corner, title and artist (hover for the album; click any of them to bring the app to the front), ⏮ ⏯ ⏭, and a progress bar with the time played and the time left. Click or drag the bar to jump; while dragging only the bar moves, and the player jumps when you let go. In Music, ⏮ goes back to the start of the track first, as Music's own button does. If macOS doesn't allow Arlowe Audio Router to control one of them, a notice with a button to the Automation settings shows here instead |
| A browser's section (**Google Chrome**) | Only with the [Chrome extension](setup.md#5-install-the-chrome-extension-optional), and only while a tab plays or is paused: a player per tab, like Currently Playing's, with the browser's icon on the cover's corner. Clicking the cover, title or artist brings the tab and its window to the front. ⏮ and ⏭ are greyed out when the page has none (a single video). A crossed-out speaker after the title: the tab is muted. Live streams have no progress bar, and on pages that don't allow jumping the bar only shows the position. Two Chrome profiles share one section |
| Notices | Only when something needs you: System Audio Recording not allowed, the volume keys needing Accessibility, a `settings.json` that couldn't be read. Each has a button to fix it. |
| **Output Devices** | Every output device, the default first, with a slider and a mute button for the device's own volume. Badges show *Default*, *Volume Keys* (the device the keys control) and *Hidden*. Devices without a volume control (often HDMI or DisplayPort) say so |
| A device's icon | Click it to pick another icon: speakers, HomePod, headphones, earbuds, AirPods, laptop, display, TV, AirPlay. **Automatic** goes back to the one Arlowe Audio Router picks from how the device is connected (USB, Bluetooth, HDMI, …). Saved in `settings.json` |
| 👁 next to Output Devices | **Show in Lists**: every device as a checklist; uncheck one to hide it from the panel, Raycast's lists and the widgets, check it to show it again. Unplugged hidden devices are listed too. The eye is crossed out while any device is hidden. Right-clicking a device also offers **Hide Device** (or **Show Device**) |
| Renaming a device | Right-click it ▸ **Rename…**: the name becomes a text field. Return saves, Esc keeps the old name; an empty name goes back to macOS's. The new name shows everywhere: the panel, Raycast's lists, the widgets and the volume overlay. **Reset to macOS Name** in the same menu undoes it, and hovering a renamed device shows macOS's name. Saved in `settings.json` |
| ⌨ next to Output Devices | **Volume Keys Control**: pick the device the volume keys control, or *System Default* to give them back to macOS. Green while a device is set |
| **Routed Apps** | Each routed app with its status (*Active*, *Waiting for App*, *Device Missing*, *No Permission*, *Error*) and ▶ while it plays. Under it, every device it plays on, with a slider and mute button for the app's level there. Dragging plays the new level at once; it's saved when you let go |
| 🔈 on an app | The devices it plays on, as a checklist: check one to add it at 100 %, uncheck to remove it (the last one stops routing the app). **Stop Routing** at the bottom |
| ⊕ next to Routed Apps | **Route an App**: apps that are playing (or have played) sound and have no rule yet, each with the devices to route it to. **More Apps in Raycast…** opens Route App Audio, which lists every installed app |
| ⋯ | The update check (when it last ran, what it found) with **Check for Updates Now**; **Install Command Line Tool…** for the [`arlowe` command](cli.md) (or Uninstall, and a warning when `arlowe` points at another copy); and details for checking how routing works: the API socket, the permission's raw result, each rule's taps and learned helpers, every device's UID (with Copy UID), and how playing apps' processes were classified |
| Bottom | Launch at Login, Show settings.json, Quit (⌘Q) |

Click a section's title (Currently Playing, a browser's, Output Devices, Routed Apps) to hide or show it. While
hidden, a badge counts what's in it. The panel remembers which sections are hidden, each browser's on its own: Chrome
can stay collapsed while Currently Playing is open.

Hidden devices are left out of the panel's lists, unless one is in use (the default output, or the device the volume
keys control).

Currently Playing asks Spotify and Music what they're playing once a second, only while the panel is open, and never
asks an app that isn't running (that would launch it). The first time, macOS asks whether Arlowe Audio Router may control
each app; see [Permissions](../README.md#permissions) (*Automation: Spotify and Music*). Other players (Podcasts, Safari,
Firefox) aren't shown: macOS has no way for one app to read what another is playing, so each player needs its own
support. Browser tabs come from the extension instead: it sends Arlowe Audio Router what a tab plays as it changes, so the
browser sections need no polling.

## Raycast: Route App Audio

| Section | Shows |
|---|---|
| System | the default output's own volume (the macOS slider) as a bar, with the same volume keys as the apps |
| Permission | only when System Audio Recording isn't granted; ↵ opens the settings |
| Saved Rules | each routed app with its volume, device and status. An app on several devices gets a row per device, marked *Main* and *Also*, each with its own volume and status |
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
- **⌘⇧C Copy Bundle ID**, **⌘R Refresh**. If Arlowe Audio Router isn't running, ↵ starts it.

The list updates by itself while it's open: volume keys, devices plugged in, apps starting to play and changes from
elsewhere show up without ⌘R.

An app's volume only ever turns it down (100 % = as the app plays it), and comes on top of the device's own volume.

## Raycast: Active Audio Device and Reset Audio Device

**Active Audio Device** lists the output devices, the system default first, each with its own volume bar. ↵ makes one
the device the volume keys (F10/F11/F12) control instead of the system default output. **⌥→ Louder** and **⌥←
Quieter** change any listed device's own volume in 5 % steps. **Reset Audio Device** (also ⌃X in that list) hands the
keys back to macOS. The panel's ⌨ menu does the same.

- The choice is saved and survives unplugging: while the device is missing, the keys work as usual.
- Taking the keys needs **Accessibility** (System Settings ▸ Privacy & Security ▸ Accessibility). Arlowe Audio Router asks
  the first time you pick a device, and only uses it while one is set.
- ⌥⇧ + a volume key gives quarter steps, as on macOS.
- **⌘E Rename…** gives a device a name of its own, as the panel's Rename… does: leave the field empty for macOS's
  name. A renamed device shows macOS's name under it (and is found by it), and has **Reset to macOS Name**.

## Volume overlay

macOS doesn't show its volume overlay for keys Arlowe Audio Router takes, so Arlowe Audio Router shows its own: the device's name
and level, under the menu bar of the screen with the mouse. In Raycast Settings ▸ Extensions ▸ Arlowe Audio Router:

- **Volume Overlay** turns it off or on.
- **Volume Overlay Position** puts it top left, top middle or top right (the default).

The extension sends them to the app the next time a command or widget runs, and the app saves them in
[settings.json](settings-json.md). The Raycast settings win: a hand-edit of settings.json is undone at that next run.

## Hidden devices

**Hide Device** (⌃H in Active Audio Device, or a ring's actions in Output Levels) takes a device you never use, such as
a monitor's DisplayPort audio, out of the device lists: Active Audio Device, Route to ▸, Output Levels and the
panel. **Hidden Devices** at the bottom of Active Audio Device lists them, unplugged ones too, with **Show Device**.

Hiding never breaks anything in use: a rule routed to a hidden device keeps playing there, and a hidden device that's
the default output or the active device stays listed, tagged Hidden.

## Raycast widgets

Add them in Raycast ▸ Manage Widgets ▸ Arlowe Audio Router.

- **Output Levels** shows every output device as a ring filled to its own volume, live, the default first. Clicking a
  ring mutes or unmutes that device; its actions also have Louder/Quieter, Volume ▸, Make Active Audio Device and Hide
  Device.
- **Routed Apps** lists the routed apps, playing ones first: each app's icon (its name on hover) with its devices and
  status. Clicking one opens Route App Audio; Stop Routing is in its actions.
- **Audio Overview** shows three numbers: the system volume (click to mute or unmute; Louder/Quieter in its actions),
  how many apps are routed, and how many of their routes (one app on one device) are playing.
