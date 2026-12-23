# How it works

**Control.** Raycast, the `arlowe` command, or any script talks to Arlowe Audio Router over a local socket; the rules are saved in
`settings.json`, and the router turns them into routes.

```mermaid
flowchart LR
    raycast["Raycast extension,<br/>arlowe command<br/>or a script"] -->|"HTTP/JSON over<br/>~/Library/Application Support/Arlowe/ctl.sock"| app["Arlowe Audio Router<br/>(menu bar)"]
    app -.->|"GET /v1/events:<br/>the whole state after every change"| raycast
    app <--> store["RulesStore"]
    store <--> json[("settings.json")]
    app --> router["Router"]
    router -->|"starts and stops"| routes["a route per app<br/>and device"]
```

**Audio.** One route for each device a routed app plays on. Apps without a rule never go through Arlowe Audio Router.

```mermaid
flowchart LR
    music["Routed app<br/>(Music)"] --> tap["Process tap<br/>takes the app's audio,<br/>mutes it everywhere else"]
    tap --> aggregate["Private aggregate device<br/>around the output device"]
    aggregate --> ioproc["IOProc<br/>copies the audio in real time,<br/>at the app's volume there"]
    ioproc --> device["Rule's output device<br/>(EarPods)"]
    other["Apps without a rule<br/>(Safari)"] --> default["Default output<br/>(speakers)"]
```

**Browser tabs.** What a tab plays goes from the page to the panel (solid arrows); the panel's buttons go back the
same way (dotted). Details [below](#browser-tabs).

```mermaid
flowchart LR
    subgraph browser["Chrome (or another Chromium browser)"]
        hook["page-hook.ts<br/>the page's own world"] -->|"postMessage"| content["content.ts<br/>each frame"]
        content -->|"runtime message"| worker["background.ts<br/>service worker"]
    end
    worker -->|"native messaging<br/>(stdin)"| host["Arlowe Audio Router's own binary<br/>as the host (NativeHost)"]
    host -->|"PUT /v1/browsers/{id}/sessions<br/>over ctl.sock"| app["Arlowe Audio Router"]
    app --> panel["Panel: a section<br/>per browser"]
    app -.->|"GET /v1/browsers/{id}/commands<br/>(stream)"| host
    host -.->|"native messaging<br/>(stdout)"| worker
    worker -.->|"to the tab's frame"| content
    content -.->|"the page's own button,<br/>if it has one"| hook
```

For each device a routed app plays on, Arlowe Audio Router creates:

1. a **process tap** on the app, which takes its audio and mutes it everywhere else;
2. a private **aggregate device** around the output device;
3. an **IOProc** that copies the tapped audio into that device in real time, at the app's volume there.

Apps without a rule are never touched.

- **Bundle-ID taps** (macOS 26): a tap names the app by bundle ID and follows it across quits and relaunches, so a
  rule works before the app is even running.
- **Hybrid taps**: helper processes with the app's own ID prefix (`com.google.Chrome.helper`) are added to that
  bundle tap and remembered in `settings.json`. Shared helpers attributed to the app (Safari's `com.apple.WebKit.GPU`)
  get an extra tap on their exact process.
- **Several devices per app**: each device is its own independent route, so unplugging one leaves the others playing.
- **Router**: one place decides which taps should exist from the rules, connected devices, running apps and
  permission, compares that with what runs, and starts or stops the difference. Unplug a rule's device and its app
  falls back to the default output; plug it back in and the route returns.
- **Volume** changes ramp the running route's level; they never rebuild the tap.
- **Crash-safe**: taps and aggregates are private to the process, so macOS removes them if Arlowe Audio Router dies, even
  with `kill -9`, and the apps play normally again.
- **Volume keys**: while a device is set to take them, an event tap catches F10/F11/F12 (with Accessibility) and
  changes that device instead of the default output.
- **Live updates**: clients subscribe to `GET /v1/events` and get the whole state again after every change.

The source is commented for learning: start at
[`AppModel.swift`](../Arlowe/App/Model/AppModel.swift), then
[`Router.swift`](../Arlowe/AudioEngine/Routing/Router.swift) and
[`RouteSession.swift`](../Arlowe/AudioEngine/Routing/RouteSession.swift). The experiments behind the design are in
the [spike notes](spike-notes.md).

## Browser tabs

macOS can't tell Arlowe Audio Router what a web page plays, and Chrome can't be asked over AppleScript without allowing
JavaScript from Apple Events. So Arlowe Audio Router has its own Chrome extension ([`chrome-extension/`](../chrome-extension/)):

1. **In each page**, a script in the page's own JavaScript world (`page-hook.ts`, before the page's scripts run)
   wraps the page's Media Session (the title, artist and artwork it gives Chrome's media controls, and its ⏮ ⏭
   handlers) and `HTMLMediaElement.prototype.play` (to see audio that's never added to the page, as Spotify Web's
   isn't). A content script (`content.ts`) watches the page's `<video>`/`<audio>` events, builds the frame's session
   and sends it only when it changed: steady playback sends nothing, the panel moves the progress bar on itself.
2. **The service worker** (`background.ts`) keeps one session per tab (an embedded player's frame, or the page) and
   sends the list to Arlowe Audio Router about half a second after the last change.
3. **Native messaging.** Chrome starts Arlowe Audio Router's own binary as the extension's *host*: `Main.swift` sees Chrome's
   arguments and runs `NativeHost` instead of the app. The host reads Chrome's messages on stdin and passes them on
   over `ctl.sock` (`PUT /v1/browsers/{id}/sessions`), keeping a commands stream open
   (`GET /v1/browsers/{id}/commands`). While that stream is open the browser counts as connected; when Chrome quits
   or the extension is turned off, its tabs go. The host retries while Arlowe Audio Router isn't running.
4. **Commands** from the panel go back the same way: Arlowe Audio Router ▸ commands stream ▸ host ▸ extension ▸ the tab's
   frame, which presses the page's own button when it has one (YouTube's next), else plays, pauses or seeks the
   element itself.

The API is in [api.md](api.md#browser-sessions); the experiments behind it are in the
[spike notes](spike-notes.md#spike-notes-chrome-tabs-phase-131-2026-12-22).

## The `arlowe` command

The command ([`Arlowe/CLI/`](../Arlowe/CLI/), usage in [cli.md](cli.md)) is a second program built from the same
project and shipped inside the app as `Contents/Helpers/arlowe-cli`. It's only a client: it never touches
CoreAudio or `settings.json`, so the app stays the one place that decides anything, and the command can't disagree
with the panel or Raycast.

1. **Shared code, not a copy.** The API's types and the socket client live in
   [`Arlowe/Shared/`](../Arlowe/Shared/), compiled into both the app and the command, so both read and write the same
   JSON by construction.
2. **One request at a time.** The command reads the whole state (`GET /v1/state`), resolves the names you typed
   (exact ID, exact name, then a unique start of one), and plans the requests a change needs: muting an app on
   three devices is three `PUT`s, and a `route` that replaces devices sets the new one first, then removes the
   others, so the app never goes silent in between. Then it sends them in order and reports what was done.
3. **Starting the app.** If the socket isn't there, every command but `status` opens the app it's inside (found
   from its own path, through the `/usr/local/bin/arlowe` link) and waits up to 5 seconds for the socket.
4. **Tab completion** is ArgumentParser's generated script for each shell, built into the app. For app and device
   names the script runs the command again, which reads the state with a 0.3-second limit and prints the names;
   it never starts the app.
5. **Installing** is two symbolic links, made by the app with the administrator password
   (`App/Support/CommandLineTool.swift`).

## Limitations

- A personal tool: the Raycast extension runs in development mode (it isn't in the Store), and the app is signed for
  development, not notarized.
- Relies on two private macOS functions (TCC permission check, responsible-process lookup). If a future macOS removes
  them, permission shows as `unknown` and Safari's helper can't be attributed.
- Bluetooth output works (tested with Sony WH-1000XM6; drift compensation is off for Bluetooth, as it causes crackle
  there). It plays about 0.2 s behind wired devices, so one app on both in one room echoes.
- A rule in **Error** is retried on the next change, not on a timer.
- Switching a rule's device, or changing the default under a default-following rule, rebuilds its tap: a gap of a
  few milliseconds, no crossfade.
- While a rule is inactive (device missing, no permission) its app plays untapped, so at full volume.
- Browser tabs: Chrome and the browsers built on it (Edge, Brave, Arc, Vivaldi, Chromium), not Safari or Firefox; the
  extension is loaded unpacked, and only Chrome has been tested. Tabs opened before the extension was
  loaded need a reload. A page that plays only through Web Audio (no `<audio>`/`<video>`) shows only what its Media
  Session says, if anything.
