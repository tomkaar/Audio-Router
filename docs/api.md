# Arlowe Audio Router socket API (v1)

The contract between the Arlowe Audio Router helper app and its clients (the Raycast extension, the `arlowe`
command, curl). The helper is the
single source of truth; clients hold no state of their own.

Source: the schema is in `Arlowe/Shared/` (`APIModels.swift`, `APIModels+Browser.swift`), shared with the command
line tool; the behaviour in `Arlowe/App/Server/` (`APIRoutes.swift`, `BrowserRoutes.swift`). A test
(`APIRoutesTests.jsonFieldNamesAreTheContract`) pins the field names below.

## Connecting

| | |
|---|---|
| Transport | HTTP/1.1 over a Unix domain socket |
| Socket | `~/Library/Application Support/Arlowe/ctl.sock` |
| Access | File mode `0600`: only the user running Arlowe Audio Router |
| Connection | One request per connection. The server answers with `Connection: close` and hangs up |
| Host header | Ignored (curl requires a host in the URL; use `localhost`) |

```sh
S=~/Library/Application\ Support/Arlowe/ctl.sock
curl -s --unix-socket "$S" http://localhost/v1/state
```

Node (Raycast):

```ts
http.request({ socketPath, path: "/v1/state", method: "GET" }, …)
```

**Helper not running.** Connecting fails with `ENOENT` (no socket file) or `ECONNREFUSED` (a stale file left by a
crash; the next launch replaces it). Start the helper with `open -b com.tommyk.Arlowe`, then retry for a few
seconds: the socket opens last in the startup sequence, once routes are already in place.

## Conventions

- Request and response bodies are JSON (`Content-Type: application/json; charset=utf-8`), with keys in sorted order.
- Request bodies need a `Content-Length` header. `Transfer-Encoding` is refused (501). Node's `http` and curl send
  `Content-Length` for small bodies by default.
- Limits: request head ≤ 16 KB (431), body ≤ 64 KB (413). A request not complete within 5 seconds gets 408.
- Optional fields are **left out** when they have no value (never `null`).
- Bundle IDs in paths: letters, digits, `.`, `-`, `_`. They're matched case-insensitively against existing rules,
  so `COM.APPLE.MUSIC` and `com.apple.Music` name the same rule.

### Errors

Every non-2xx response has this body:

```json
{ "error": { "code": "device_not_found", "message": "No connected output device with UID nope" } }
```

`code` is stable, for programs. `message` is for people (fine to show in a toast).

| Status | `code` | When |
|---|---|---|
| 400 | `invalid_body` | `PUT` body isn't JSON or has a field of the wrong type; `deviceUID` is empty; both `deviceUID` and `followsSystemDefault: true`; `followsSystemDefault: false` without `deviceUID`; a new rule without either |
| 400 | `invalid_volume` | `volume` is outside 0…1 |
| 400 | `invalid_name` | `PUT /v1/devices/{deviceUID}/name` with a name over 100 characters |
| 400 | `no_default_output` | `PUT /v1/system-volume` while there's no default output device |
| 400 | `volume_unsupported` | `PUT /v1/system-volume` or `/v1/devices/{deviceUID}/volume`: the device has no (settable) volume or mute control |
| 500 | `coreaudio_error` | a device's volume couldn't be set (the message has the CoreAudio error) |
| 400 | `invalid_bundle_id` | the `{bundleId}` path segment isn't a bundle ID |
| 400 | `device_not_found` | `deviceUID` isn't a connected output device right now (rules, a new destination, active device, `PUT /v1/default-output`), or a connected input (`PUT /v1/default-input`) |
| 404 | `device_not_found` | `PUT /v1/devices/{deviceUID}/volume` or `/name`, or `PUT /v1/input-devices/{deviceUID}/volume`, for a device that isn't connected (the path names it, hence 404) |
| 400 | `invalid_device` | the `{device}` path segment of a destination, or the `{deviceUID}` of a hidden device or hidden input, is empty |
| 404 | `rule_not_found` | `PUT /v1/rules/{bundleId}/destinations/…` for an app without a rule |
| 400 | `invalid_browser_id` | the `{id}` of a `/v1/browsers/{id}/…` path isn't 1–64 letters, digits and `-` |
| 400 | `invalid_session` | `PUT /v1/browsers/{id}/sessions`: a `state` other than `playing`/`paused`, a negative or non-finite `position`/`duration`/`readAt`, or a `tabId` twice |
| 400 | `too_many_sessions` | `PUT /v1/browsers/{id}/sessions` with more than 100 sessions |
| 409 | `browser_not_connected` | `PUT /v1/browsers/{id}/sessions` while that browser's commands stream isn't open |
| 400 | `invalid_command` | `POST /v1/browsers/{id}/commands`: `command` isn't `playPause`, `previous`, `next`, `seek` or `focus` |
| 400 | `invalid_position` | `POST /v1/browsers/{id}/commands`: `seek` without a `position` of 0 or more |
| 404 | `browser_not_found` | `POST /v1/browsers/{id}/commands` for a browser that isn't connected |
| 404 | `tab_not_found` | `POST /v1/browsers/{id}/commands` for a tab that browser has no session for |
| 400 | `bad_request` | malformed HTTP (request line, header, `Content-Length`, percent-encoding) |
| 404 | `not_found` | no such path |
| 405 | `method_not_allowed` | path exists, method doesn't; the `Allow` header lists the valid ones |
| 408 | `request_timeout` | request not complete within 5 s |
| 413 | `content_too_large` | body over 64 KB |
| 431 | `request_header_fields_too_large` | request head over 16 KB |
| 500 | `save_failed` | `settings.json` couldn't be written; nothing changed |
| 500 | `shutting_down` | the helper is quitting |
| 501 | `not_implemented` | `Transfer-Encoding` was sent |
| 505 | `http_version_not_supported` | not HTTP/1.0 or 1.1 |

## Endpoints

### `GET /v1/state`

Everything a client shows, in one response.

```json
{
  "version": "0.1.0",
  "permission": "granted",
  "devices": [
    { "uid": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "name": "Desk EarPods", "systemName": "EarPods", "transport": "usb", "isDefault": false, "volume": 0.5, "muted": false, "isHidden": false },
    { "uid": "1E6DD35B-0000-0000-0220-0104B5462778_0C80D020", "name": "LG ULTRAGEAR", "systemName": "LG ULTRAGEAR", "transport": "displayport", "isDefault": false, "isHidden": true },
    { "uid": "BuiltInSpeakerDevice", "name": "MacBook Pro Speakers", "systemName": "MacBook Pro Speakers", "transport": "built-in", "isDefault": true, "volume": 0.6, "muted": false, "isHidden": false }
  ],
  "apps": [
    { "bundleId": "com.apple.Music", "name": "Music", "isPlaying": true },
    { "bundleId": "com.apple.Safari", "name": "Safari", "isPlaying": false }
  ],
  "rules": [
    {
      "bundleId": "com.apple.Music",
      "appName": "Music",
      "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
      "followsSystemDefault": false,
      "deviceName": "EarPods",
      "volume": 1,
      "muted": false,
      "status": "active",
      "destinations": [
        { "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "followsSystemDefault": false, "deviceName": "EarPods", "volume": 1, "muted": false, "status": "active" },
        { "deviceUID": "58-18-62-38-AE-26:output", "followsSystemDefault": false, "volume": 0.5, "muted": false, "status": "device-missing" }
      ]
    },
    {
      "bundleId": "com.apple.Safari",
      "appName": "Safari",
      "followsSystemDefault": true,
      "deviceName": "MacBook Pro Speakers",
      "volume": 0.4,
      "muted": true,
      "status": "waiting-for-app",
      "destinations": [
        { "followsSystemDefault": true, "deviceName": "MacBook Pro Speakers", "volume": 0.4, "muted": true, "status": "waiting-for-app" }
      ]
    }
  ],
  "systemVolume": { "deviceUID": "BuiltInSpeakerDevice", "deviceName": "MacBook Pro Speakers", "volume": 0.6, "muted": false },
  "activeAudioDevice": { "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "deviceName": "EarPods", "isConnected": true, "volume": 0.5, "muted": false, "volumeKeys": "active" },
  "hiddenDevices": [
    { "deviceUID": "1E6DD35B-0000-0000-0220-0104B5462778_0C80D020", "deviceName": "LG ULTRAGEAR", "isConnected": true }
  ],
  "settings": { "showVolumeHUD": true, "volumeHUDPosition": "topRight" },
  "inputDevices": [
    { "uid": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:2", "name": "Desk EarPods", "systemName": "EarPods Microphone", "transport": "usb", "isDefault": false, "volume": 0.49, "muted": false, "isHidden": false },
    { "uid": "BuiltInMicrophoneDevice", "name": "MacBook Pro Microphone", "systemName": "MacBook Pro Microphone", "transport": "built-in", "isDefault": true, "volume": 0.75, "muted": false, "isHidden": false }
  ],
  "hiddenInputs": []
}
```

| Field | Notes |
|---|---|
| `version` | helper version (`CFBundleShortVersionString`) |
| `permission` | see [Permission](#permission). Anything but `granted` means nothing is routed |
| `devices` | connected output devices, sorted by `name`. Excludes input-only devices, devices CoreAudio itself hides, and Arlowe Audio Router's own internal devices. Includes devices hidden with `PUT /v1/hidden-devices/…`, marked `isHidden` |
| `devices[].uid` | stable identifier; survives reconnects and reboots. Use it in `PUT` |
| `devices[].name` | the name to show: the one the user gave the device in Arlowe Audio Router, else macOS's (see [Device names](#device-names)) |
| `devices[].systemName` | macOS's name for the device, from its driver. The same as `name` unless the device was renamed. Absent from helpers older than renaming |
| `devices[].transport` | see [Transport](#transport) |
| `devices[].isDefault` | the output selected in System Settings ▸ Sound. At most one device |
| `devices[].volume` | optional: the device's **own** volume, 0…1 (what Control Center or the volume keys change for it), read live. Absent if it has no volume control (often HDMI/DisplayPort), or for a moment after it's plugged in |
| `devices[].muted` | optional: the device's own mute. Absent if it can't mute |
| `devices[].isHidden` | hidden from the device pickers (see [Hidden devices](#hidden-devices)): leave it out of lists to pick or browse devices, not out of what already uses it |
| `apps` | apps with audio processes right now (connected to the audio system, playing or not), sorted by name. Helper processes (Safari's WebKit GPU process, Chrome's helpers) are folded into their app. Excludes Arlowe Audio Router itself |
| `apps[].isPlaying` | the app, or one of its helpers, is sending audio to an output |
| `rules` | every saved rule, sorted by app name |
| `rules[]` | a rule's flat device, volume and mute fields describe its **main** destination, the first of `destinations` (see [Several devices](#several-devices)) |
| `rules[].appName` | optional: the saved name, else the running app's name; absent if neither is known |
| `rules[].deviceUID` | optional: the rule's fixed device. Absent when `followsSystemDefault` is true |
| `rules[].followsSystemDefault` | `true`: the rule routes to whatever the default output is, following every change (see [Following the default](#following-the-default)) |
| `rules[].deviceName` | optional: the device the rule routes to (for a default-following rule, the current default). While a fixed device is unplugged (status `device-missing`), the name settings.json remembers for it; absent if none is known, or there's no default output |
| `rules[].volume` | 0…1, see [Volume](#volume). Always present; `1` for rules saved before volume existed. Kept while muted |
| `rules[].muted` | `true`: silenced. Independent of `volume`, so unmuting brings the same level back |
| `rules[].status` | see [Rule status](#rule-status) |
| `rules[].error` | optional: only with `status: "error"`, the reason |
| `rules[].destinations` | every device the app plays on, main first; always at least one. Each has `deviceUID` (optional), `followsSystemDefault`, `deviceName` (optional, as for the rule), its own `volume` and `muted`, and its own `status` (see [Destination status](#destination-status)) and `error` |
| `systemVolume` | optional: the default output device's own volume and mute (what the macOS slider and volume keys change), read live. Absent if there's no default output |
| `systemVolume.volume` | optional: 0…1, as the system slider shows it. Absent if the device has no volume control (often HDMI/DisplayPort) |
| `systemVolume.muted` | optional: absent if the device can't mute |
| `activeAudioDevice` | optional: the device the volume keys control instead of the default output (see [Active audio device](#active-audio-device)). Absent when not set |
| `activeAudioDevice.deviceName` | optional: the name to show (as `devices[].name`), or the remembered one while it's unplugged |
| `activeAudioDevice.isConnected` | `false` while it's unplugged; the keys then work as usual until it's back |
| `activeAudioDevice.volume` | optional: the device's own volume, 0…1, read live. Absent while unplugged, or if the device has no volume control (the up/down keys then go to macOS) |
| `activeAudioDevice.muted` | optional: absent while unplugged, or if the device can't mute (the mute key then goes to macOS) |
| `hiddenDevices` | every hidden device, connected or not, in the order they were hidden; empty when none is. Each has `deviceUID`, `deviceName` (optional: the name to show, else the remembered one) and `isConnected`. Lists the unplugged ones too, so they can be shown again |
| `settings` | the user's preferences for the helper, saved in settings.json (see `PUT /v1/settings`) |
| `settings.showVolumeHUD` | `true` (the default, also for a settings.json without it): Arlowe Audio Router shows its own volume overlay for the volume keys it takes. `false`: no overlay for those keys |
| `settings.volumeHUDPosition` | where that overlay shows, under the menu bar of the screen with the mouse: `topLeft`, `topMiddle` or `topRight` (the default, also for a settings.json without it or with a value this version doesn't know). Absent from helpers older than the setting |
| `inputDevices` | connected input devices (microphones), sorted by `name`, the same fields as `devices` for the input side (see [Input devices](#input-devices)). Absent from helpers older than inputs |
| `inputDevices[].isDefault` | the input selected in System Settings ▸ Sound ▸ Input: what most apps record from. At most one device |
| `inputDevices[].volume` | optional: the input's gain, 0…1. Absent if it has no gain control |
| `inputDevices[].muted` | optional: the input's mute. Absent if it can't mute |
| `inputDevices[].isHidden` | hidden as an input (`hiddenInputs`); separate from the device's `isHidden` as an output |
| `hiddenInputs` | every hidden input, connected or not, like `hiddenDevices`. `isConnected` means connected as an input |
| `browserSessions` | what browser tabs play, from the browser extension (see [Browser sessions](#browser-sessions)): every connected browser's sessions, oldest connection first. Always present, empty without the extension. Absent from helpers older than it |
| `activeAudioDevice.volumeKeys` | whether Arlowe Audio Router has the keys: `active`; `needs-accessibility` (not granted: the keys still change the default output; open `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`); `tap-failed` (granted, but macOS refused the tap: usually a stale grant, remove Arlowe Audio Router from the list and add it again) |

### `PUT /v1/rules/{bundleId}`

Create a rule, or change an existing one. Every field is optional: a field left out keeps its current value, so
`PUT` works as a partial update.

Request body:

```json
{ "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "appName": "Music", "volume": 0.4 }
{ "followsSystemDefault": true, "volume": 0.4 }
```

| Field | Notes |
|---|---|
| `deviceUID` | route to this device. Must be a connected output device (`devices[].uid`) |
| `followsSystemDefault` | `true`: route to the system default, following changes. Not together with `deviceUID`. (`false` only makes sense with a `deviceUID`, which already implies it) |
| | A new rule needs one of the two. For an existing rule, leaving both out keeps its output |
| `appName` | optional display name, remembered for when the app isn't running. Defaults to the existing rule's name, then the running app's name |
| `volume` | optional, 0…1. Defaults to the existing rule's volume, then `1` |
| `muted` | optional. Defaults to the existing rule's, then `false`. Independent of `volume`: setting one never changes the other (a client may couple them, as Raycast does when you change the volume of a muted app) |

Response `200`: the rule, in the same shape as `rules[]` in `/v1/state`, with its status **after** the change
has been applied (the helper reconciles before answering):

```json
{ "appName": "Music", "bundleId": "com.apple.Music", "deviceName": "EarPods", "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "followsSystemDefault": false, "muted": false, "status": "active", "volume": 0.4 }
```

- A change of output moves the app's audio within a few milliseconds (the route is rebuilt).
- A volume or mute change never rebuilds the route: the audio fades to the new level within one buffer (~10 ms), without a
  gap or click. `{"volume": 0.4}` alone does exactly that, and works while the rule's device is unplugged too (no
  device check, since no device was given).
- Learned helper bundle IDs of an existing rule are always kept.

Errors: `invalid_bundle_id`, `invalid_body`, `invalid_volume`, `device_not_found`, `save_failed`.

### `PUT /v1/system-volume`

Set the default output device's own volume and/or mute, as the macOS volume slider would. This is the device's level
for **everything** it plays; rule volumes scale individual apps before that, and both apply.

```json
{ "volume": 0.5, "muted": false }
```

Both fields optional and independent (setting the volume doesn't unmute; a client may couple them, as Raycast does).
Response `200`: the new `systemVolume` object, as in `/v1/state`.

Errors: `invalid_body`, `invalid_volume`, `no_default_output`, `volume_unsupported`, `coreaudio_error`.

### `PUT /v1/devices/{deviceUID}/volume`

The same for **any** connected output device, default or not: its own volume and/or mute, as Control Center or Audio
MIDI Setup would set them. Percent-encode the UID (`encodeURIComponent`); UIDs often contain `:` `,` and spaces.

```json
{ "volume": 0.5, "muted": false }
```

Both fields optional and independent, as above. Response `200`: the device as listed in `/v1/state` `devices[]`,
with its new `volume` and `muted`. The change also reaches `GET /v1/events`, like any other change to a device's level.

Errors: `invalid_body`, `invalid_volume`, `device_not_found` (404), `volume_unsupported`, `coreaudio_error`.

### `PUT /v1/devices/{deviceUID}/name`

Gives a connected device (an output, an input, or both) Arlowe Audio Router's own name (see
[Device names](#device-names)), as the menu bar panel's Rename… does. Percent-encode the UID, as for the volume.

```json
{ "name": "Desk Speakers" }
```

The name is trimmed. Blank, or macOS's own name, goes back to macOS's name. At most 100 characters. Saved in
settings.json. Response `200`: the device as listed in `/v1/state` `devices[]`, with its new `name`. The change
reaches `GET /v1/events`.

Errors: `invalid_body` (no `name` string), `invalid_name` (too long), `device_not_found` (404), `save_failed`.

### `DELETE /v1/devices/{deviceUID}/name`

Back to macOS's name. Any UID, connected or not. Response `204`, whether or not the device was renamed.

### `PUT /v1/default-output`

Makes a connected output the default output, as System Settings ▸ Sound ▸ Output does: where every app without a
rule plays. Rules that follow the system default move with it.

```json
{ "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1" }
```

Response `200`: the device as listed in `devices[]` (with `isDefault: true`). The change reaches `GET /v1/events`, also
when it's made in System Settings.

Errors: `invalid_body`, `device_not_found` (400: not a connected output; an input-only device isn't one),
`coreaudio_error`.

New after 0.4.1, for the `arlowe` command line tool's `devices default`. Older versions answer `404 not_found`.

### `PUT /v1/active-device`

Make the volume keys control this device instead of the default output.

```json
{ "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1" }
```

The device must be connected (`devices[].uid`). Setting it again replaces the previous one. Response `200`: the
`activeAudioDevice` object, as in `/v1/state`, with `volumeKeys` already up to date. If Accessibility isn't granted,
the helper shows the system's Accessibility dialog at this point.

Errors: `invalid_body`, `device_not_found`, `save_failed`.

### `DELETE /v1/active-device`

Back to normal: the volume keys control the default output again (the key tap is gone before the response). No
device's volume is changed. Response `204`, also when none was set.

Errors: `save_failed`.

### `PUT /v1/hidden-devices/{deviceUID}`

Hide a device from the device pickers (see [Hidden devices](#hidden-devices)). No body. Percent-encode the UID. Any
UID is accepted, connected or not; a connected device's name is remembered so it can be named while unplugged. Hiding
it again changes nothing. Response `200`: the `hiddenDevices[]` entry.

Errors: `invalid_device`, `save_failed`.

### `DELETE /v1/hidden-devices/{deviceUID}`

Show it in the pickers again. Response `204`, also when it wasn't hidden.

Errors: `invalid_device`, `save_failed`.

### `PUT /v1/default-input`

Makes a connected input the default input, as System Settings ▸ Sound ▸ Input does.

```json
{ "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:2" }
```

Response `200`: the input as listed in `inputDevices[]`. The change reaches `GET /v1/events`, also when it's made in
System Settings.

Errors: `invalid_body`, `device_not_found` (400: not a connected input; an output-only device isn't one),
`coreaudio_error`.

### `PUT /v1/input-devices/{deviceUID}/volume`

An input's own gain and/or mute, as `PUT /v1/devices/{deviceUID}/volume` does for outputs. Percent-encode the UID.
Body `{ "volume": 0.5, "muted": false }`, both optional and independent. **Setting the gain never unmutes**: a muted
mic stays muted until `muted: false` is sent. A device with a mic and a speaker has separate input and output
levels; this changes only the input's. Response `200`: the input as listed in `inputDevices[]`.

Errors: `invalid_body`, `invalid_volume`, `device_not_found` (404), `volume_unsupported`, `coreaudio_error`.

### `PUT /v1/hidden-inputs/{deviceUID}`

Hides an input from the input lists, as `PUT /v1/hidden-devices/…` does for outputs; the device's output side (if it
has one) stays as it is. No body. Any UID. Response `200`: the `hiddenInputs[]` entry.

Errors: `invalid_device`, `save_failed`.

### `DELETE /v1/hidden-inputs/{deviceUID}`

Shows it in the input lists again. Response `204`, also when it wasn't hidden.

Errors: `invalid_device`, `save_failed`.

### `PUT /v1/settings`

Change the helper's preferences. Every field optional: what's left out keeps its value.

```json
{ "showVolumeHUD": false, "volumeHUDPosition": "topLeft" }
```

Response `200`: all the settings, as `settings` in `/v1/state`.

Errors: `invalid_body` (also for a `volumeHUDPosition` other than `topLeft`, `topMiddle`, `topRight`), `save_failed`.

### `GET /v1/events`

A [Server-Sent Events](https://html.spec.whatwg.org/multipage/server-sent-events.html) stream of the state, for a
client that stays open (Raycast's list): no polling, and changes made elsewhere (the volume keys, a device plugged in,
an app starting to play, another client's `PUT`) show up within milliseconds.

```
HTTP/1.1 200 OK
Content-Type: text/event-stream; charset=utf-8
Cache-Control: no-cache
Connection: close

event: state
data: {"apps":[…],"devices":[…],"permission":"granted","rules":[…],"systemVolume":{…},"version":"0.1.0"}

: keep-alive

event: state
data: {…}
```

- `event: state`: `data` is exactly the `GET /v1/state` body (compact JSON, one line). Sent **at once** on connect,
  then after every change. Every event is the complete state, never a delta: just replace what you have.
- Identical states are never sent twice in a row. A burst of changes in one moment becomes one event.
- A slow reader only ever gets the newest state; older undelivered ones are dropped (each is complete anyway).
- `: keep-alive` comment lines every 15 seconds; ignore lines starting with `:`. They let the helper notice a client
  that vanished.
- The response has no `Content-Length`: the body runs until the connection closes. It ends when the client hangs up
  or Arlowe Audio Router quits; reconnect after a short delay to resume (the first event brings you up to date).

```sh
curl -N --unix-socket "$S" http://localhost/v1/events
```

### `GET /v1/browsers/{id}/commands`

For the browser extension's native messaging host (one host process per browser, started by the browser; see
[Browser sessions](#browser-sessions)), not for other clients. A Server-Sent Events stream like `GET /v1/events`:
**while it's open, the browser `{id}` is connected**; when it closes, the browser and its sessions are dropped.
`{id}` is the host's own ID for the connection (a UUID; 1–64 letters, digits and `-`). Query parameters, optional:
`bundleID` and `name` of the browser app (`?bundleID=com.google.Chrome&name=Google%20Chrome`).

```
event: connected
data: {"id":"3F2A…"}

event: command
data: {"command":"seek","position":60,"tabId":12}
```

- `event: connected` first, at once.
- `event: command` for each `POST /v1/browsers/{id}/commands`: `command` is `playPause`, `previous`, `next`,
  `seek` (with `position` in seconds) or `focus`, for the tab `tabId`.
- Opening it again with the same `{id}` replaces the old stream (which ends); the sessions are kept.
- `: keep-alive` comments every 15 seconds, as on `/v1/events`.

### `PUT /v1/browsers/{id}/sessions`

The browser's tab sessions, **the whole list** every time: a tab left out is gone. Needs the browser's commands
stream open (else `409 browser_not_connected`). At most 100 sessions, each `tabId` once.

```json
{ "sessions": [ {
  "tabId": 12, "title": "Self Aware", "artist": "Temper City", "album": "",
  "artwork": [ { "src": "https://lh3.googleusercontent.com/…", "sizes": "544x544" } ],
  "state": "playing", "position": 36.2, "duration": 181, "readAt": 1797962331019,
  "isLive": false, "muted": false, "canPrevious": true, "canNext": true, "canSeek": true,
  "url": "https://music.youtube.com/watch?v=…"
} ] }
```

Required: `tabId`, `title`, `state` (`playing` | `paused`). The rest is optional: missing texts are empty, missing
flags `false`. `position` is in seconds at `readAt` (milliseconds since 1970, the browser's `Date.now()`).

Response `204`. Errors: `invalid_browser_id`, `invalid_body`, `invalid_session`, `too_many_sessions`,
`browser_not_connected`.

### `POST /v1/browsers/{id}/commands`

A command for one tab: Arlowe Audio Router passes it to the browser over its commands stream.

```json
{ "tabId": 12, "command": "seek", "position": 60 }
```

`command`: `playPause`, `previous`, `next`, `seek` (needs `position`, seconds), or `focus` (brings the tab and
its window to the front; Arlowe Audio Router's panel also activates the browser app). Response `202` with no body:
accepted, not done. The tab carries it out, and its next session shows the result.

Errors: `invalid_browser_id`, `invalid_body`, `invalid_command`, `invalid_position`, `browser_not_found`,
`tab_not_found`.

```sh
# Pretend to be a browser: keep this open in one terminal…
curl -N --unix-socket "$S" "http://localhost/v1/browsers/test/commands?name=Test"
# …and in another, report a tab and send it a command (it shows up in the first terminal):
curl --unix-socket "$S" -X PUT http://localhost/v1/browsers/test/sessions \
  -H 'Content-Type: application/json' -d '{"sessions":[{"tabId":1,"title":"Song","state":"playing"}]}'
curl --unix-socket "$S" -X POST http://localhost/v1/browsers/test/commands \
  -H 'Content-Type: application/json' -d '{"tabId":1,"command":"playPause"}'
```

### `DELETE /v1/rules/{bundleId}`

Stop routing an app: it plays on the system default output again.

Response `204` with no body, **also when no rule existed**: deleting is idempotent, so clients don't need to check
first.

Errors: `invalid_bundle_id`, `save_failed`.

### `PUT /v1/rules/{bundleId}/destinations/{device}`

Also play the app on another device, or change its level on one it already plays on (the main destination
included). `{device}` is a `devices[].uid`, percent-encoded (`encodeURIComponent`: UIDs can have spaces, commas and
colons), or `default` for the system default output. The rule must exist: create it with `PUT /v1/rules/{bundleId}`.

Request body (optional; an empty body or `{}` changes nothing):

```json
{ "volume": 0.5, "muted": false }
```

- A **new** destination is added at the end, at the given level (default: volume `1`, unmuted). Its device must be
  connected (`device_not_found` otherwise); `default` needs no check.
- An **existing** destination keeps its place and changes only the fields given: no device check (works while
  unplugged), no route rebuild, just a fade, and the other destinations are untouched.

Response `200`: the whole rule, as in `rules[]`, after the change has been applied.

Errors: `invalid_bundle_id`, `invalid_device`, `invalid_body`, `invalid_volume`, `rule_not_found`, `device_not_found`,
`save_failed`.

### `DELETE /v1/rules/{bundleId}/destinations/{device}`

Stop playing the app on that device; the other destinations play on without a gap. Removing the main destination
makes the next one main. Removing the **last** destination removes the whole rule (the app plays on the system
default again).

Response `204` with no body, also when there was no such rule or destination.

Errors: `invalid_bundle_id`, `invalid_device`, `save_failed`.

## Values

### Rule status

| `status` | Meaning | Audio |
|---|---|---|
| `active` | routed, and the app has audio processes | on the rule's device |
| `waiting-for-app` | routed, app not running. Takes effect the moment it starts | (app silent) |
| `device-missing` | the rule's device isn't connected (default-following rule: there's no default output Arlowe Audio Router can use). Restored automatically when it reconnects | on the system default |
| `no-permission` | System Audio Recording isn't granted; nothing is routed | on the system default |
| `error` | starting the route failed; `error` has the reason. Retried on the next change of rules, devices, apps or permission | on the system default |
| `pending` | saved but not yet evaluated (only seen in the instant before the helper finishes starting) | on the system default |

A rule with several destinations sums them up: the first destination's `error` if any (a failure is never hidden
behind a device that plays), otherwise `active`/`waiting-for-app` while **at least one** destination plays.
`device-missing` (and the fallback to the system default) only when **none** can.

### Destination status

`destinations[].status` has the same values, for that one device, plus one:

| `status` | Meaning |
|---|---|
| `device-missing` | this device isn't connected. Unlike a whole rule, the app does **not** fall back to the default while another destination plays: it stays tapped |
| `same-device` | this destination resolves to a device an earlier destination already plays the app on (`default`, and the current default device by UID), so it isn't played twice. When the default changes, both play |

### Several devices

A rule can play its app on more than one device at once, each with its own volume and mute: one independent route
per device (its own tap of the app on its own device's clock). Unplugging one leaves the others playing; a volume
change on one never touches the others. Bluetooth devices play roughly 150–250 ms behind wired ones, so mixing them
in one room sounds like an echo.

`PUT /v1/rules/{bundleId}` sets the **main** destination and keeps the others. Moving the main destination onto a
device that's already an extra destination merges the two (the main one's level wins).

### Permission

| `permission` | Meaning | What a client can do |
|---|---|---|
| `granted` | routing works | – |
| `denied` | the user turned it off | open System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording (`x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`) |
| `notDetermined` | never asked | the helper asks at launch; the menu has "Request Access" |
| `unknown` | the helper can't read the status (private macOS API unavailable) | as `denied` |

Changes made in System Settings are noticed within about 5 seconds.

### Following the default

A rule with `followsSystemDefault: true` routes to whatever is selected in System Settings ▸ Sound (or the menu
bar's Sound menu), and moves when that changes, keeping its volume. Without a rule an app plays there anyway; the rule
is what gives it a volume. The move rebuilds the tap, so there's a gap of a few milliseconds.

### Volume

A rule's `volume` scales the app's audio on its routed device: `1` leaves it as the app plays it, `0` is silent.
The scale is perceptual: the helper applies gain = volume², so `0.5` sounds about half as loud (−12 dB) rather than
barely quieter. It only ever attenuates (no boost above the app's own level), and it's independent of the device's
own volume in System Settings, which still applies on top.

`muted: true` silences the rule's app the same way (level 0, the same fade) without forgetting `volume`.

While a rule isn't active (device missing, no permission), its app plays on the system default **at full volume**:
volume is part of the route, not of the app.

### Active audio device

Saved in `settings.json` as the top-level `activeAudioDevice`. While it's set and connected, the helper takes over the
volume keys (F10/F11/F12) and changes that device's own volume and mute instead of the default output's: 1/16 per
press, 1/64 with ⌥⇧, up/down also unmute. It stays set through unplugging: while the device is missing, the keys go
to macOS as usual. So does any key the device can't do (up/down without a volume control, mute without a mute), and
any press with ⌘, ⌃ or ⌥ alone (⌥ + a volume key opens Sound settings).

Taking the keys needs Accessibility (System Settings ▸ Privacy & Security ▸ Accessibility); the helper only installs
its event tap while an active device is set and the permission is granted. Granting is noticed within about 5 s.

### Hidden devices

A device you never use (a monitor's DisplayPort or HDMI audio, a virtual device) can be hidden, so it doesn't crowd
the lists. Saved in settings.json. The helper still lists it in `devices` (with `isHidden: true`) and treats it like any
other device; hiding is for clients:

- **Leave it out** of lists to pick or browse devices: where to route an app, the active audio device, device widgets.
- **Keep it** where it's already in use: a rule routed to it (it keeps playing there, and its row names it), the system
  volume if macOS makes it the default output, the active audio device if it is one.

### Input devices

`inputDevices` lists the microphones, with the default input and each one's own gain and mute: what System Settings
▸ Sound ▸ Input shows. The helper only reads and sets those settings; it never reads audio from a microphone, so it
needs no Microphone permission. It can't choose which input a particular app records from: apps follow the default
input, unless they have their own setting.

A device with both a mic and a speaker (EarPods, AirPods, a headset) is listed in `devices` and in `inputDevices`
under the same UID. Its name and icon are one per device; its levels and hiding are per side. Using a Bluetooth
headset's mic switches it to its hands-free mode, which lowers its playback quality while the mic is in use.

### Browser sessions

Browser tabs don't tell macOS apps what they play, so Arlowe Audio Router's browser extension does (phase 13). In each page
it reads the player and its Media Session, and sends one session per playing or paused tab. Chrome starts Arlowe Audio Router's
own binary as the extension's native messaging host, and the host passes the sessions to the running Arlowe Audio Router
(`PUT /v1/browsers/{id}/sessions`) and the commands back (`GET /v1/browsers/{id}/commands`).

`browserSessions[]` in the state:

| Field | |
|---|---|
| `browserId` | the connection it came over: one per browser host process |
| `browserBundleId`, `browserName` | optional: the browser app (`com.google.Chrome`, `Google Chrome`); absent if the host couldn't tell |
| `tabId` | the browser's ID for the tab, unique within that browser while it's open |
| `title`, `artist`, `album` | from the page's Media Session; `title` falls back to the page title, the others may be empty |
| `artwork` | the page's images, several sizes: `src` (an address) and optional `sizes` (`"300x300"`). May be empty |
| `state` | `playing` or `paused` |
| `position`, `duration` | optional: seconds. `duration` is absent while unknown and for live streams |
| `readAt` | optional: when `position` was read, milliseconds since 1970. While playing, the position now is `position + (Date.now() - readAt) / 1000` |
| `isLive` | a live stream: no length, no progress bar |
| `muted` | the page's player is muted: the tab plays, silently |
| `canPrevious`, `canNext`, `canSeek` | which controls the page offers |
| `url` | optional: the tab's address, if the browser sent it |

A browser that disconnects (it quits, the extension is turned off) takes its sessions with it.

### Device names

macOS doesn't let apps rename most output devices, so Arlowe Audio Router keeps its own names (renamed in the menu bar
panel or with [`PUT /v1/devices/{deviceUID}/name`](#put-v1devicesdeviceuidname), saved in settings.json). Every name
the API gives for a device is the name to show: `devices[].name`, a rule's and destination's `deviceName`,
`systemVolume.deviceName`, `activeAudioDevice.deviceName`, `hiddenDevices[].deviceName`, and the same for inputs
(`inputDevices[].name`, `hiddenInputs[].deviceName`). There's one name per device, so both sides of a headset share
it. Where unplugged devices are named (`activeAudioDevice`, `hiddenDevices`, `hiddenInputs`), a renamed one keeps its
name. Only `systemName` is always macOS's. A rename is a state change like any other: `GET /v1/events` sends it.

### Transport

`built-in`, `usb`, `bluetooth`, `bluetooth-le`, `hdmi`, `displayport`, `airplay`, `thunderbolt`, `virtual`,
`aggregate`, `other`.

## TypeScript types

For the Raycast extension's `api.ts`:

```ts
export type Permission = "granted" | "denied" | "notDetermined" | "unknown";
export type RuleStatus = "active" | "waiting-for-app" | "device-missing" | "no-permission" | "error" | "pending";
export type DestinationStatus = RuleStatus | "same-device";
export type Transport =
  | "built-in" | "usb" | "bluetooth" | "bluetooth-le" | "hdmi" | "displayport"
  | "airplay" | "thunderbolt" | "virtual" | "aggregate" | "other";

export interface Device {
  uid: string;
  name: string;
  systemName?: string;
  transport: Transport;
  isDefault: boolean;
  volume?: number;
  muted?: boolean;
  isHidden: boolean;
}
export interface HiddenDevice { deviceUID: string; deviceName?: string; isConnected: boolean }
// In State: inputDevices?: Device[]; hiddenInputs?: HiddenDevice[] (absent from helpers older than inputs)
export type VolumeHUDPosition = "topLeft" | "topMiddle" | "topRight";
export interface Settings { showVolumeHUD: boolean; volumeHUDPosition?: VolumeHUDPosition }
export interface PutSettingsBody { showVolumeHUD?: boolean; volumeHUDPosition?: VolumeHUDPosition }
export interface App { bundleId: string; name: string; isPlaying: boolean }
export interface Rule {
  bundleId: string;
  appName?: string;
  deviceUID?: string;
  followsSystemDefault: boolean;
  deviceName?: string;
  volume: number;
  muted: boolean;
  status: RuleStatus;
  error?: string;
  destinations: Destination[];
}
export interface Destination {
  deviceUID?: string;
  followsSystemDefault: boolean;
  deviceName?: string;
  volume: number;
  muted: boolean;
  status: DestinationStatus;
  error?: string;
}
export interface SystemVolume { deviceUID: string; deviceName: string; volume?: number; muted?: boolean }
export interface ActiveAudioDevice {
  deviceUID: string;
  deviceName?: string;
  isConnected: boolean;
  volume?: number;
  muted?: boolean;
  volumeKeys: "active" | "needs-accessibility" | "tap-failed";
}
export interface State {
  version: string;
  permission: Permission;
  devices: Device[];
  apps: App[];
  rules: Rule[];
  systemVolume?: SystemVolume;
  activeAudioDevice?: ActiveAudioDevice;
  hiddenDevices: HiddenDevice[];
  settings: Settings;
}
export interface PutActiveAudioDeviceBody { deviceUID: string }
export interface PutSystemVolumeBody { volume?: number; muted?: boolean }
export interface PutDeviceVolumeBody { volume?: number; muted?: boolean }
export interface PutRuleBody {
  deviceUID?: string;
  followsSystemDefault?: boolean;
  appName?: string;
  volume?: number;
  muted?: boolean;
}
export interface PutDestinationBody { volume?: number; muted?: boolean }
export interface ApiError { error: { code: string; message: string } }
```

## Walkthrough

```sh
S=~/Library/Application\ Support/Arlowe/ctl.sock
DEVICE='AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1'   # a uid from /v1/state

curl -s --unix-socket "$S" http://localhost/v1/state                       # what's there
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d "{\"deviceUID\":\"$DEVICE\",\"appName\":\"Music\"}" \
  http://localhost/v1/rules/com.apple.Music                                # Music → EarPods
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"volume":0.3}' http://localhost/v1/rules/com.apple.Music             # quieter, same device
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"muted":true}' http://localhost/v1/rules/com.apple.Music             # silent; {"muted":false} brings back 30%
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"volume":0.5}' http://localhost/v1/rules/com.apple.Music/destinations/BuiltInSpeakerDevice   # also on the speakers, at 50%
curl -si --unix-socket "$S" -X DELETE \
  http://localhost/v1/rules/com.apple.Music/destinations/BuiltInSpeakerDevice   # not on the speakers any more (204)
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"followsSystemDefault":true}' http://localhost/v1/rules/com.apple.Music   # follow the default, keep 30%
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"volume":0.5}' http://localhost/v1/system-volume                    # the macOS volume to 50%
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"muted":true}' http://localhost/v1/devices/BuiltInSpeakerDevice/volume   # mute the speakers, default or not
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d "{\"deviceUID\":\"$DEVICE\"}" http://localhost/v1/active-device          # volume keys → EarPods
curl -si --unix-socket "$S" -X DELETE http://localhost/v1/active-device      # volume keys → default again (204)
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"showVolumeHUD":false}' http://localhost/v1/settings                # no volume overlay
curl -s --unix-socket "$S" -X PUT -H 'Content-Type: application/json' \
  -d '{"volumeHUDPosition":"topMiddle"}' http://localhost/v1/settings      # overlay top middle
curl -s --unix-socket "$S" -X PUT \
  http://localhost/v1/hidden-devices/1E6DD35B-0000-0000-0220-0104B5462778_0C80D020    # hide the LG monitor's audio
curl -si --unix-socket "$S" -X DELETE \
  http://localhost/v1/hidden-devices/1E6DD35B-0000-0000-0220-0104B5462778_0C80D020    # show it again (204)
curl -si --unix-socket "$S" -X DELETE http://localhost/v1/rules/com.apple.Music   # back to default (204)
```

## Versioning

Paths start with `/v1`. Within v1, fields may be **added** (clients must ignore unknown fields) but not renamed,
removed or changed in meaning. Anything else gets `/v2`.

One exception so far: `rules[].deviceUID` became optional when `followsSystemDefault` was added. The Raycast
extension, the only client, changed in the same commit.
