# settings.json

Everything AudioRouter remembers is in `~/Library/Application Support/AudioRouter/settings.json`: the rules, the device
the volume keys control, hidden devices, device icons and settings. The panel's **Show settings.json** reveals it in Finder.

It can be edited by hand. Relaunch AudioRouter afterwards: it reads the file at startup.

```json
{
  "version" : 1,
  "rules" : [
    {
      "bundleID" : "com.apple.Music", "appName" : "Music",
      "deviceUID" : "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "volume" : 0.5,
      "extraOutputs" : [ { "followsSystemDefault" : true, "volume" : 0.8, "muted" : false } ]
    },
    { "bundleID" : "com.apple.Safari", "appName" : "Safari", "followsSystemDefault" : true, "volume" : 0.4, "muted" : true }
  ],
  "activeAudioDevice" : { "deviceUID" : "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "deviceName" : "EarPods" },
  "hiddenDevices" : [ { "deviceUID" : "1E6DD35B-0000-0000-0220-0104B5462778_0C80D020", "deviceName" : "LG ULTRAGEAR" } ],
  "deviceIcons" : [ { "deviceUID" : "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1", "deviceName" : "EarPods", "icon" : "earbuds" } ],
  "settings" : { "showVolumeHUD" : true, "volumeHUDPosition" : "topRight" }
}
```

| Field | Meaning |
|---|---|
| `rules[]` | One per routed app, by `bundleID`. Its main device is either a `deviceUID` or `"followsSystemDefault": true` (whatever System Settings ▸ Sound has selected) |
| `volume`, `muted` | The app's level on that device: 0…1 (default 1) and mute (default false). Optional |
| `extraOutputs` | More devices the app plays on at the same time, each with its own `deviceUID` or `followsSystemDefault`, `volume` and `muted`. Only written when there are any |
| `helperBundleIDs` | Filled in automatically: helper processes learned for the app (Chrome's, say) |
| `activeAudioDevice` | Optional: the device the volume keys control instead of the default output. `deviceName` is remembered for while it's unplugged |
| `hiddenDevices` | Optional: devices left out of the device lists ([Hidden devices](usage.md#hidden-devices)) |
| `deviceIcons` | Optional: icons picked in the panel instead of the automatic one. `icon` is one of `speaker`, `hifiSpeaker`, `stereoSpeakers`, `homePod`, `headphones`, `earbuds`, `airPods`, `laptop`, `display`, `tv`, `airPlay`; any other value shows the automatic icon |
| `settings.showVolumeHUD` | The [volume overlay](usage.md#volume-overlay) on or off. Missing = on |
| `settings.volumeHUDPosition` | `topLeft`, `topMiddle` or `topRight`. Missing, or a value AudioRouter doesn't know, = `topRight` |

Device UIDs are in the panel's ⋯ ▸ Output Devices ▸ device ▸ Copy UID, or in [`GET /v1/state`](api.md).

A file that can't be read is moved to `settings.corrupt.json`, and AudioRouter starts with no rules.
