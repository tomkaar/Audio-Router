# Troubleshooting

## Logs

Everything AudioRouter does is in the unified log:

```sh
log stream --level info --predicate 'subsystem == "com.tommyk.AudioRouter"'
log show --last 1h --info --predicate 'subsystem == "com.tommyk.AudioRouter" AND category == "routing"'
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
| `keys` | the volume keys AudioRouter takes, and what they changed |

## Common problems

| Symptom | Cause and fix |
|---|---|
| Raycast: "AudioRouter isn't running" | Press ↵ to start it, or run `scripts/install.sh` if it isn't installed |
| Rules show **No Permission** | Allow AudioRouter under System Audio Recording (see [Setup](setup.md)). Noticed within ~5 s |
| Permission is stuck or the prompt never comes | Remove AudioRouter from the list in System Settings (–), or reset it with `tccutil reset AudioCapture com.tommyk.AudioRouter` (the service behind `kTCCServiceAudioCapture`; untested here), then relaunch AudioRouter to get the prompt again |
| The panel's ⋯ menu says `API: Another AudioRouter is already serving …` | Two copies are running (e.g. Xcode's and the installed one). Quit one |
| A rule shows **Device Missing** | The device isn't connected; the app plays on the default output until it is |
| A rule shows **Error** | Hover the status in the panel or the tag in Raycast for the reason, or see ⋯ ▸ Rules ▸ the app; check the `routing` log. Retried on the next change of rules, devices, apps or permission |
| Chrome or a browser tab isn't routed | The audio comes from a helper process. Play something once while routed: the helper is learned and the tap rebuilt (`Learned helpers for …` in the log) |
| The volume keys still change the default output | AudioRouter needs Accessibility; the panel shows a notice with a button. If it's granted but the notice says macOS refused the tap, remove AudioRouter from the Accessibility list and add it again (a grant from an older build) |
| The panel says "Running from a build folder" under Launch at Login | Launch at Login would point at that build. Install with `scripts/install.sh` and use the installed copy |
| Leftover devices in Audio MIDI Setup | Shouldn't happen (all private); AudioRouter removes any public `AudioRouter-*` aggregate at launch |
| A new Raycast widget doesn't show in Manage Widgets | Reset the extension's settings in Raycast (restarting or re-importing isn't enough) |
