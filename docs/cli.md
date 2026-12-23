# The `arlowe` command

`arlowe` controls Arlowe Audio Router from the terminal: list apps and devices, mute, set volumes and route apps. It
comes inside the app and talks to it over the same local socket as the Raycast extension, so it does nothing the
app can't, and needs no permissions of its own.

```console
$ arlowe status
Arlowe Audio Router 0.5.0 · permission granted
Output   EarPods 60%
Input    MacBook Pro Microphone 60%
Routed   Music → MacBook Pro Speakers 100% · not running
         Spotify → EarPods 60% · ▶ playing

$ arlowe apps volume spotify 40
Spotify set to 40% on EarPods.
```

- [Install](#install)
- [Commands](#commands)
- [Naming apps and devices](#naming-apps-and-devices)
- [Output and exit codes](#output-and-exit-codes)
- [Tab completion](#tab-completion)
- [Versions](#versions)

## Install

In the menu bar panel: **⋯ ▸ Install Command Line Tool…**, then your administrator password. It creates two links:

| Link | Points at |
|---|---|
| `/usr/local/bin/arlowe` | `/Applications/Arlowe.app/Contents/Helpers/arlowe-cli` |
| `/usr/local/share/zsh/site-functions/_arlowe` | `/Applications/Arlowe.app/Contents/Resources/Completions/_arlowe` |

Open a new terminal and `arlowe --help` works. They're links, so updating the app updates the command too.

- **Install from the copy in /Applications.** The links point at the copy you install from; one in Xcode's build
  folder breaks with the next clean build. The ⋯ menu says when the copy runs from a build folder.
- **The ⋯ menu shows where it stands:** *not installed*, *installed*, or that `arlowe` *points at another copy*
  (another build, or an app that moved). Then **Point arlowe at This Copy…** fixes it.
- **Uninstall Command Line Tool…** removes both links.
- **Only its own links.** If `/usr/local/bin/arlowe` is another program, Arlowe Audio Router leaves it alone and says
  so. A `_arlowe` that isn't its own is skipped.

**By hand**, without the menu (the same links):

```sh
sudo mkdir -p /usr/local/bin /usr/local/share/zsh/site-functions
sudo ln -sf /Applications/Arlowe.app/Contents/Helpers/arlowe-cli /usr/local/bin/arlowe
sudo ln -sf /Applications/Arlowe.app/Contents/Resources/Completions/_arlowe /usr/local/share/zsh/site-functions/_arlowe
```

Inside the app the command is the file `arlowe-cli`; the link gives it the name you type.

## Commands

| Command | What it does |
|---|---|
| `arlowe status` | The app's version, permission, default output and input, and every routed app. **Never starts the app** |
| `arlowe apps list [--all]` | Routed apps and apps playing now. `--all`: every app with audio, system processes too |
| `arlowe apps mute <app> [--device <device>]` | Mutes the app on every device it plays on, or on one |
| `arlowe apps unmute <app> [--device <device>]` | Unmutes it, the same way |
| `arlowe apps volume <app> <0–100> [--device <device> \| --all]` | Sets the app's volume, and unmutes it |
| `arlowe apps route <app> <device> [--add]` | Plays the app on that device **instead of** where it plays now. `--add`: on that device **too** |
| `arlowe apps unroute <app> [--device <device>]` | Removes the rule: the app plays on the system default again. With `--device`, only that device |
| `arlowe devices list [--all]` | Output devices, the default first. Hidden ones only when something uses them; `--all`: every one |
| `arlowe devices default <device>` | Makes the device the default output, as System Settings ▸ Sound does |
| `arlowe devices volume <device> <0–100>` | Sets the device's own volume (what the volume keys change), and unmutes it |
| `arlowe devices mute <device>` / `unmute <device>` | Mutes or unmutes the device itself |

`arlowe help <command>` or `arlowe <command> --help` explains each one.

- **An app without a rule** gets one when you mute it or set its volume: a rule that follows the system default, as
  in Raycast. It keeps playing where it did.
- **An app on several devices:** `mute` and `unmute` act on all of them. `volume` asks which one, `--device`, or
  `--all` for every one; it won't guess.
- **`default` as the device** means the system default output: `apps route Music default` makes Music follow it, and
  `devices volume default 30` sets the default device's volume.
- **Volumes** are percent: `40` or `40%`.
- **Starts the app.** Every command but `status` starts Arlowe Audio Router if it isn't running (the copy the command
  belongs to), waits up to 5 seconds for it, and says so on stderr.

## Naming apps and devices

Names are case-insensitive, and the first of these that matches anything decides:

1. **The exact ID**: an app's bundle ID (`com.spotify.client`), a device's UID (from `arlowe devices list`).
2. **The exact name**: the app's name, or the device's name or its original macOS name (for a renamed device).
3. **The start of a name or ID**, if only one matches: `spot` is Spotify, `ear` is the EarPods.

Anything else is an error that changes nothing, and lists what there is:

```console
$ arlowe apps mute s
Error: "s" matches 2 apps: Safari and Spotify. Be more specific or use the bundle ID.
```

- **Only the start** of a name matches: `speakers` doesn't find "MacBook Pro Speakers", `mac` does.
- **An app that isn't running** can be routed by its bundle ID: `arlowe apps route com.apple.Music EarPods`.
- **Quote names with spaces**: `arlowe devices default "AirPods Pro"`. Tab completion quotes them for you.

## Output and exit codes

**Tables for people, JSON for scripts.** The lists print a table; `--json` on `status`, `apps list` and `devices
list` prints the app's own JSON instead (the shapes in [api.md](api.md#get-v1state)). Changing commands print one
line saying what changed.

```sh
arlowe devices list --json | jq -r '.devices[] | select(.isDefault) | .name'
```

- **Volumes in percent**, `muted` instead of a level when muted.
- **Symbols and colors only in a terminal.** Piped into another command, `▶` becomes `playing`, `→` becomes `->`,
  and there are no colors. `NO_COLOR=1` turns colors off in the terminal too.
- **Errors go to stderr**, starting with `Error:`; the result goes to stdout.

| Exit code | Means |
|---|---|
| `0` | Done (also when there was nothing to change) |
| `1` | It failed: the app couldn't be started, or refused the change |
| `2` | No such app or device, or the name matches several |
| `3` | `status` only: the app isn't running |
| `64` | Wrong usage: an unknown command or option, a volume outside 0–100 |

When a change needs several requests (setting the volume on every device) and one fails, the message says which were
done and which weren't.

## Tab completion

Tab completes the commands, options, and the **names of your apps and devices**:

- `arlowe apps route spo<Tab>` completes to `Spotify`.
- `arlowe apps route Spotify <Tab>` offers your output devices and `default` (hidden devices left out).
- `arlowe apps volume Spotify 40 --device <Tab>` offers only the devices Spotify plays on.
- `arlowe apps unroute <Tab>` offers only routed apps.

Names come from the running app. While it isn't running, Tab offers no names, and never starts it.

**zsh** works after installing: the link in `/usr/local/share/zsh/site-functions` is on zsh's default search path.
If Tab offers nothing in a new terminal, zsh's completion cache is older than the link:
`rm -f ~/.zcompdump*; exec zsh`.

**bash** (add to `~/.bashrc` or `~/.bash_profile`):

```sh
source /Applications/Arlowe.app/Contents/Resources/Completions/arlowe.bash
```

**fish** (not tested):

```sh
ln -s /Applications/Arlowe.app/Contents/Resources/Completions/arlowe.fish ~/.config/fish/completions/arlowe.fish
```

The app's build writes these scripts with `arlowe --generate-completion-script zsh|bash|fish`, which also works by
hand.

## Versions

`arlowe --version` is the command's version, which is the version of the app it came in. `arlowe status` adds a
line when the running app's version differs (an older copy still running after an update, say):

```console
Note: arlowe 0.5.0, app 0.4.1. Restart Arlowe Audio Router to update it.
```

A command that needs a newer app than the one running says so, and changes nothing:

```console
$ arlowe devices default earpods
Error: This needs a newer Arlowe Audio Router than the one running (0.4.1; arlowe is 0.5.0). Update the app, or
restart it if you just did.
```
