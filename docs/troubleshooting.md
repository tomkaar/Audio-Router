# Troubleshooting

## Logs

Everything Arlowe Audio Router does is in the unified log:

```sh
log stream --level info --predicate 'subsystem == "com.tommyk.Arlowe"'
log show --last 1h --info --predicate 'subsystem == "com.tommyk.Arlowe" AND category == "routing"'
```

| Category | What |
|---|---|
| `app` | startup, shutdown, Launch at Login, changes from the menu bar panel that failed |
| `api` | every request with status and time: `PUT /v1/rules/com.apple.Music → 200 (2ms)` |
| `permission` | System Audio Recording status changes |
| `devices` | output devices connected/disconnected, default output |
| `processes` | apps starting/stopping playback (`Playing: Safari via com.apple.WebKit.GPU`) |
| `rules` | settings.json loaded, rules and settings saved/removed |
| `routing` | routes started/stopped, learned helpers, tap errors |
| `keys` | the volume keys Arlowe Audio Router takes, and what they changed |
| `browser` | the Chrome extension's host: Chrome's host file written, the host connecting to Arlowe Audio Router, commands for tabs that are gone |

The Chrome extension logs to its own console: `chrome://extensions` ▸ Arlowe Audio Router ▸ **service worker**. There
`status()` shows whether it reaches Arlowe Audio Router and what it sent last, and `debug(true)` logs every session; the
other helpers are in the [extension's README](../chrome-extension/README.md#debugging).

## Common problems

| Symptom | Cause and fix |
|---|---|
| Raycast: "Arlowe Audio Router isn't running" | Press ↵ to start it, or run `scripts/install.sh` if it isn't installed |
| Rules show **No Permission** | Allow Arlowe Audio Router under System Audio Recording (see [Setup](setup.md)). Noticed within ~5 s |
| Permission is stuck or the prompt never comes | Remove Arlowe Audio Router from the list in System Settings (–), or reset it with `tccutil reset AudioCapture com.tommyk.Arlowe` (the service behind `kTCCServiceAudioCapture`; untested here), then relaunch Arlowe Audio Router to get the prompt again |
| The panel's ⋯ menu says `API: Another Arlowe Audio Router is already serving …` | Two copies are running (e.g. Xcode's and the installed one). Quit one |
| A rule shows **Device Missing** | The device isn't connected; the app plays on the default output until it is |
| A rule shows **Error** | Hover the status in the panel or the tag in Raycast for the reason, or see ⋯ ▸ Rules ▸ the app; check the `routing` log. Retried on the next change of rules, devices, apps or permission |
| Chrome or a browser tab isn't routed | The audio comes from a helper process. Play something once while routed: the helper is learned and the tap rebuilt (`Learned helpers for …` in the log) |
| The volume keys still change the default output | Arlowe Audio Router needs Accessibility; the panel shows a notice with a button. If it's granted but the notice says macOS refused the tap, remove Arlowe Audio Router from the Accessibility list and add it again (a grant from an older build) |
| The panel says "Running from a build folder" under Launch at Login | Launch at Login would point at that build. Install with `scripts/install.sh` and use the installed copy |
| Leftover devices in Audio MIDI Setup | Shouldn't happen (all private); Arlowe Audio Router removes any public `Arlowe-*` aggregate at launch |
| No section for Chrome in the panel | Is the extension on in `chrome://extensions`, and Arlowe Audio Router running? Then reload the tab: tabs opened before the extension was loaded (or reloaded) don't have it. `status()` in the service worker's console says whether it reaches Arlowe Audio Router |
| Chrome has a section but Edge, Brave, Arc or Vivaldi doesn't | Arlowe Audio Router writes the host file only for browsers installed when it starts: restart Arlowe Audio Router, then press ↻ on the extension in that browser. The `browser` log says `Host manifest for Arc written: …` with the path. Still nothing? That browser may read another folder: tell us which |
| The service worker's console says *Receiving end does not exist* | The extension was reloaded while the tab stayed open: reload the tab |
| The service worker's console logs *Specified native messaging host not found* | Arlowe Audio Router writes Chrome's host file at launch: start Arlowe Audio Router, then press ↻ on the extension. Running Arlowe Audio Router from Xcode points the file at the Xcode build; the installed copy points it back when it next starts |
| A tab shows the wrong position or length | The page plays from an element the extension can't reach (only Web Audio, say). `playing()` in the service worker's console lists what each frame reports |
| A new Raycast widget doesn't show in Manage Widgets | Reset the extension's settings in Raycast (restarting or re-importing isn't enough) |
