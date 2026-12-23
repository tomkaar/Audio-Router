# Arlowe Audio Router for Chrome

A Chrome extension that tells Arlowe Audio Router what your tabs are playing (YouTube, YouTube Music, Spotify Web, Twitch,
embedded players, …), so its menu bar panel can show and control them: one section per browser, a player per tab.

It sends Arlowe Audio Router what each tab plays (one session per tab) through Arlowe Audio Router's native messaging host, and
carries out the panel's buttons. What it can see and send is in the main
[README](../README.md#extensions) (*Browser Extension*); how it works in [How it works](https://arlowe.example/docs/how-it-works#browser-tabs).
The sessions are also in Arlowe Audio Router's API: `curl --unix-socket ~/Library/Application\ Support/Arlowe/ctl.sock http://localhost/v1/state`
(`browserSessions`).

The extension's ID is fixed by the public `key` in `public/manifest.json`: **`oonpihdjfcceobdjooiehggbdkfblknl`**.
Arlowe Audio Router allows exactly that ID in the host manifest it writes on launch
(`~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.tommyk.arloweaudiorouter.json`), and Chrome then
starts Arlowe Audio Router's own binary as the host (see `Arlowe/App/Main.swift`).

## Build and load

```sh
cd chrome-extension
npm install
npm run build        # or: npm run watch
npm test             # session logic (node --test)
npm run typecheck
```

Then in Chrome: `chrome://extensions` ▸ turn on **Developer mode** ▸ **Load unpacked** ▸ choose `chrome-extension/dist`.
After a rebuild, press ↻ on the extension, then **reload the tabs you test**: content scripts aren't added to tabs
that were open before, and a page's Media Session handlers are only seen if the hook was there before the page set them.

## How it fits together

| File | Runs in | Does |
|---|---|---|
| `src/page-hook.ts` | the page's own JavaScript (`world: "MAIN"`), at `document_start` | wraps `navigator.mediaSession` (`setActionHandler`, `setPositionState`, `metadata`, `playbackState`), keeps what the page set, runs the page's handlers on request; wraps `HTMLMediaElement.prototype.play` to report the elements the page plays outside the document (Spotify Web) and play, pause and seek them |
| `src/content.ts` | every frame, isolated world | watches `<video>`/`<audio>` events, builds the frame's session, sends it only when it changed, carries out commands |
| `src/background.ts` | the service worker | keeps every frame's session, sends one per tab to Arlowe Audio Router's host ~0.5 s after the last change, reconnects, passes commands to the tab's frame, console helpers |
| `src/media.ts` | (shared by content.ts and page-hook.ts) | reading a media element; which ones content.ts sees itself |
| `src/session.ts` | (pure logic, shared) | picking the media element, building a session, "same as last sent?" |
| `src/tabs.ts` | (pure logic) | one session per tab (which frame), Arlowe Audio Router's shape, reconnect delays |
| `src/messages.ts` | (types, shared) | the messages between the three |

`build.ts` runs one Vite build per script, each as a single classic script (IIFE): Chrome loads content scripts as
plain scripts, and the hook must run before the page's own scripts.

## Debugging

Open the service worker's console: `chrome://extensions` ▸ Arlowe Audio Router ▸ **service worker**. It logs the host
connection (`[host] connected to Arlowe Audio Router …`, `[host] Arlowe Audio Router is running`) and problems. Helpers:

```js
status()                     // the host connection, Arlowe Audio Router, and the list last sent
debug(true)                  // log every session and message ("[session] tab … frame …"); debug(false) stops
playing()                    // table of tabs that play or have a session, per frame ("shown": the one Arlowe Audio Router gets)
send(123, "playPause")       // also "previous", "next"
send(123, "next", "handler") // force the page's own handler; "element" forces the <video>/<audio>
seek(123, 60)                // seconds; a third argument "element" or "handler"
stats()                      // session messages per tab and per minute; resetStats() starts over
reconnect()                  // drop the host connection and connect again
```
