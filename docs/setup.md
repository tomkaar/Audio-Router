# Setup

Requirements are in the [README](../README.md#requirements).

## 1. Install the app

```sh
scripts/install.sh
```

Builds a Release, quits a running AudioRouter cleanly, installs `/Applications/AudioRouter.app` and starts it. Rerun
it after pulling changes.

## 2. Allow System Audio Recording

Allow it when macOS asks, or in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording ▸ *System
Audio Recording Only*. AudioRouter routes nothing until it's granted; the menu bar panel shows a notice until then.
The purple dot in the menu bar while routing is the system's recording indicator, as expected for taps.

## 3. Launch at Login

Turn it on in AudioRouter's panel (the AudioRouter icon in the menu bar, a line splitting into two arrows).

## 4. Install the Raycast extension

```sh
cd raycast-extension
npm install
npm run dev
```

This adds the **Audio Router** extension to Raycast in development mode, rebuilt on every save. Raycast keeps it
after you stop `npm run dev`.

The widgets are in Raycast ▸ Manage Widgets ▸ Audio Router. A new development widget may only show up there after
resetting the extension's settings in Raycast.

## Next

[Using AudioRouter](usage.md).
