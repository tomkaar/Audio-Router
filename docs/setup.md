# Setup

Requirements are in the [README](../README.md#requirements).

## 1. Install the app

```sh
scripts/install.sh
```

Builds a Release, quits a running Arlo Audio Router cleanly, installs `/Applications/ArloAudioRouter.app` and starts it. Rerun
it after pulling changes.

## 2. Allow System Audio Recording

Allow it when macOS asks, or in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording ▸ *System
Audio Recording Only*. Arlo Audio Router routes nothing until it's granted; the menu bar panel shows a notice until then.
The purple dot in the menu bar while routing is the system's recording indicator, as expected for taps.

## 3. Launch at Login

Turn it on in Arlo Audio Router's panel (the Arlo Audio Router icon in the menu bar, a line splitting into two arrows).

## 4. Install the Raycast extension

```sh
cd raycast-extension
npm install
npm run dev
```

This adds the **Arlo Audio Router** extension to Raycast in development mode, rebuilt on every save. Raycast keeps it
after you stop `npm run dev`.

The widgets are in Raycast ▸ Manage Widgets ▸ Arlo Audio Router. A new development widget may only show up there after
resetting the extension's settings in Raycast.

## 5. Install the Chrome extension (optional)

For browser tabs in the panel. It isn't in the Chrome Web Store: it's loaded unpacked. Either download
`arlo-audio-router-chrome-extension-<version>.zip` from a [release](https://github.com/tomkaar/Audio-Router/releases) and
unzip it somewhere permanent (Chrome loads it from that folder), or build it here:

```sh
cd chrome-extension
npm install
npm run build
```

Then in Chrome: `chrome://extensions` ▸ turn on **Developer mode** ▸ **Load unpacked** ▸ choose the unzipped folder,
or `chrome-extension/dist` for your own build.
The same in Edge (`edge://extensions`), Brave (`brave://extensions`), Arc and Vivaldi (`chrome://extensions` works
in both): load it in each browser whose tabs you want in the panel. Each gets its own section.

- **Reload the tabs that were already open**: the browser only adds the extension to pages opened after it. A tab that
  plays and doesn't show up has usually just not been reloaded.
- Arlo Audio Router registers itself with every installed browser when it starts (for Chrome it writes
  `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.tommyk.arloaudiorouter.json`; the others get
  the same file in their own folder). Installed the extension, or the browser, before Arlo Audio Router? Start (or restart)
  Arlo Audio Router, then reload the extension (↻ in `chrome://extensions`).
- Updating: replace the folder's contents with the new release (or run `npm run build` again), press ↻ on the
  extension, then reload the tabs.

What the extension can see and send is in the [README](../README.md#the-chrome-extension-optional).

## Next

[Using Arlo Audio Router](usage.md).
