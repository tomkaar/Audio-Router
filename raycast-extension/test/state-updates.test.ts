import assert from "node:assert/strict";
import { test } from "node:test";

import type { Device, Rule, State } from "../src/api.ts";
import {
  findRule,
  volumeBar,
  volumeChange,
  withChanges,
  withSystemVolume,
  formatVolume,
  stepVolume,
  withActiveAudioDevice,
  withoutRule,
  withRule,
  defaultFirst,
  withDestination,
  withoutDestination,
  refOf,
  deviceGauge,
  withDevice,
  playingFirst,
  overview,
  pickable,
  withHidden,
  settingsToSync,
  isRenamed,
  withDeviceName,
} from "../src/state-updates.ts";

const earpods: Device = { uid: "earpods-uid", name: "EarPods", transport: "usb", isDefault: false };
const speakers: Device = {
  uid: "BuiltInSpeakerDevice",
  name: "MacBook Pro Speakers",
  transport: "built-in",
  isDefault: true,
};

const state: State = {
  version: "0.1.0",
  permission: "granted",
  devices: [earpods, speakers],
  apps: [],
  rules: [
    {
      bundleId: "com.apple.Safari",
      appName: "Safari",
      deviceUID: "earpods-uid",
      followsSystemDefault: false,
      deviceName: "EarPods",
      volume: 0.4,
      muted: true,
      status: "active",
      destinations: [
        {
          deviceUID: "earpods-uid",
          followsSystemDefault: false,
          deviceName: "EarPods",
          volume: 0.4,
          muted: true,
          status: "active",
        },
      ],
    },
  ],
};

test("withRule adds a pending rule in the helper's order", () => {
  const next = withRule(state, "com.apple.Music", "Music", earpods);
  assert.deepEqual(
    next.rules.map((r) => [r.appName, r.status]),
    [
      ["Music", "pending"],
      ["Safari", "active"],
    ],
  );
  assert.equal(next.rules[0].deviceName, "EarPods");
  assert.equal(next.rules[0].volume, 1, "a new rule starts at 100%");
  assert.equal(state.rules.length, 1, "the input state is not modified");
});

test("withRule replaces the device of an existing rule, whatever the spelling", () => {
  const next = withRule(state, "COM.APPLE.SAFARI", "", speakers);
  assert.equal(next.rules.length, 1);
  assert.deepEqual(next.rules[0], {
    bundleId: "com.apple.Safari", // saved spelling kept
    appName: "Safari", // empty name falls back to the saved one
    deviceUID: "BuiltInSpeakerDevice",
    followsSystemDefault: false,
    deviceName: "MacBook Pro Speakers",
    volume: 0.4, // volume and mute kept, as the helper does
    muted: true,
    status: "pending",
    destinations: [
      {
        deviceUID: "BuiltInSpeakerDevice",
        followsSystemDefault: false,
        deviceName: "MacBook Pro Speakers",
        volume: 0.4,
        muted: true,
        status: "pending",
      },
    ],
  });
});

test("withRule to the system default follows it: no deviceUID, the current default's name", () => {
  const next = withRule(state, "com.apple.Safari", "Safari", "system-default");
  assert.deepEqual(next.rules[0], {
    bundleId: "com.apple.Safari",
    appName: "Safari",
    followsSystemDefault: true,
    deviceName: "MacBook Pro Speakers", // the default in this state
    volume: 0.4,
    muted: true,
    status: "pending",
    destinations: [
      { followsSystemDefault: true, deviceName: "MacBook Pro Speakers", volume: 0.4, muted: true, status: "pending" },
    ],
  });
  assert.ok(!("deviceUID" in next.rules[0]), "left out, as the helper does");
});

test("withoutRule removes the rule, and is a no-op without one", () => {
  assert.equal(withoutRule(state, "com.apple.safari").rules.length, 0);
  assert.equal(withoutRule(state, "com.apple.Music"), state);
});

test("findRule matches case-insensitively", () => {
  assert.equal(findRule(state, "COM.APPLE.SAFARI")?.appName, "Safari");
  assert.equal(findRule(state, "com.apple.Music"), undefined);
});

test("withChanges changes only what it's given, and is a no-op without a rule", () => {
  const safari = state.rules[0];
  const next = withChanges(state, "COM.APPLE.SAFARI", { volume: 0.75 });
  assert.deepEqual(next.rules[0], {
    ...safari,
    volume: 0.75,
    destinations: [{ ...safari.destinations[0], volume: 0.75 }], // the main destination's, as the flat fields
  });
  assert.equal(safari.volume, 0.4, "the input state is not modified");
  assert.equal(withChanges(state, "com.apple.Safari", { muted: false }).rules[0].destinations[0].muted, false);
  assert.equal(withChanges(state, "com.apple.Music", { volume: 0.5 }), state);
});

test("withRule gives a new rule full volume, unmuted", () => {
  const next = withRule(state, "com.apple.Music", "Music", "system-default");
  const music = next.rules.find((r) => r.bundleId === "com.apple.Music");
  assert.equal(music?.volume, 1);
  assert.equal(music?.muted, false);
});

test("stepVolume moves to the next multiple of 5%, within 0…100%", () => {
  const cases: [number, "up" | "down", number][] = [
    [0.4, "up", 0.45],
    [0.4, "down", 0.35],
    [0.25, "up", 0.3],
    [0.25, "down", 0.2],
    [0.23, "up", 0.25],
    [0.23, "down", 0.2],
    [0.03, "up", 0.05],
    [0.03, "down", 0],
    [0.98, "up", 1],
    [1, "up", 1],
    [0, "down", 0],
    [0.1 + 0.2, "up", 0.35], // 0.30000000000000004 is 30%
  ];
  for (const [volume, direction, expected] of cases) {
    assert.equal(stepVolume(volume, direction), expected, `${volume} ${direction}`);
  }
});

test("formatVolume rounds to whole percents", () => {
  assert.equal(formatVolume(0.4), "40%");
  assert.equal(formatVolume(1), "100%");
  assert.equal(formatVolume(0.125), "13%");
});

test("withSystemVolume changes only what it's given, and is a no-op without a default output", () => {
  const withSystem = { ...state, systemVolume: { deviceUID: "spk", deviceName: "Speakers", volume: 0.5, muted: true } };
  assert.deepEqual(withSystemVolume(withSystem, { volume: 0.3 }).systemVolume, {
    ...withSystem.systemVolume,
    volume: 0.3,
  });
  assert.equal(withSystemVolume(state, { muted: true }), state);
});

test("withActiveAudioDevice sets a connected device, and undefined removes the field", () => {
  const set = withActiveAudioDevice(state, earpods);
  assert.deepEqual(set.activeAudioDevice, {
    deviceUID: "earpods-uid",
    deviceName: "EarPods",
    isConnected: true,
    volumeKeys: "active",
  });
  // Switching devices keeps the status: it's about Accessibility, not the device.
  const blocked = {
    ...state,
    activeAudioDevice: { ...set.activeAudioDevice!, volumeKeys: "needs-accessibility" as const },
  };
  assert.equal(withActiveAudioDevice(blocked, speakers).activeAudioDevice?.volumeKeys, "needs-accessibility");
  const cleared = withActiveAudioDevice(set, undefined);
  assert.equal("activeAudioDevice" in cleared, false);
  assert.deepEqual(cleared, state);
});

test("volumeBar puts the knob on the nearest segment", () => {
  assert.equal(volumeBar(0.6), "━━━━━━●────");
  assert.equal(volumeBar(0), "●──────────");
  assert.equal(volumeBar(1), "━━━━━━━━━━●");
  assert.equal(volumeBar(0.04), "●──────────");
  assert.equal(volumeBar(0.06), "━●─────────");
  assert.equal(volumeBar(1.5), "━━━━━━━━━━●");
});

test("volumeChange: already there, a plain change, or a change that also unmutes", () => {
  assert.deepEqual(volumeChange("Music", { volume: 1, muted: false }, 1), { already: "Music is already at 100%" });
  assert.deepEqual(volumeChange("Music", { volume: 0.4, muted: false }, 0.3), {
    changes: { volume: 0.3 },
    message: "Music: 30%",
  });
  // Muted: even the same volume is a change (it unmutes).
  assert.deepEqual(volumeChange("Music", { volume: 0.4, muted: true }, 0.4), {
    changes: { volume: 0.4, muted: false },
    message: "Music: 40%, unmuted",
  });
});

// MARK: - Destinations (phase 11)

/** Safari on the EarPods (main, 40% muted) and the speakers at 60%. */
const twoDevices: State = withDestination(state, "com.apple.Safari", { deviceUID: speakers.uid }, { volume: 0.6 });

test("withDestination adds a pending destination at the end, and keeps the main one's flat fields", () => {
  const safari = twoDevices.rules[0];
  assert.deepEqual(safari.destinations[1], {
    deviceUID: "BuiltInSpeakerDevice",
    followsSystemDefault: false,
    deviceName: "MacBook Pro Speakers",
    volume: 0.6,
    muted: false,
    status: "pending",
  });
  assert.equal(safari.deviceUID, "earpods-uid", "still the main destination's");
  assert.equal(safari.volume, 0.4);
  assert.equal(state.rules[0].destinations.length, 1, "the input state is not modified");
});

test("withDestination changes only that destination; the main one's changes show in the flat fields too", () => {
  const extra = withDestination(twoDevices, "com.apple.Safari", { deviceUID: speakers.uid }, { muted: true });
  assert.deepEqual(
    extra.rules[0].destinations.map((d) => [d.volume, d.muted, d.status]),
    [
      [0.4, true, "active"],
      [0.6, true, "pending"],
    ],
  );
  const main = withDestination(twoDevices, "com.apple.Safari", { deviceUID: "earpods-uid" }, { volume: 0.2 });
  assert.equal(main.rules[0].volume, 0.2);
  assert.equal(main.rules[0].destinations[0].volume, 0.2);
  assert.equal(main.rules[0].destinations.length, 2);
});

test("withDestination to the default, and without a rule it's a no-op", () => {
  const next = withDestination(state, "com.apple.Safari", "default");
  assert.deepEqual(next.rules[0].destinations[1], {
    followsSystemDefault: true,
    deviceName: "MacBook Pro Speakers",
    volume: 1,
    muted: false,
    status: "pending",
  });
  assert.equal(withDestination(state, "com.apple.Music", "default"), state);
});

test("withoutDestination: the next becomes main, and removing the last removes the rule", () => {
  const noMain = withoutDestination(twoDevices, "com.apple.Safari", { deviceUID: "earpods-uid" });
  const safari = noMain.rules[0];
  assert.equal(safari.destinations.length, 1);
  assert.equal(safari.deviceUID, "BuiltInSpeakerDevice");
  assert.equal(safari.volume, 0.6);
  assert.equal(safari.muted, false);
  assert.equal(withoutDestination(noMain, "com.apple.Safari", { deviceUID: speakers.uid }).rules.length, 0);
  assert.equal(withoutDestination(twoDevices, "com.apple.Safari", "default"), twoDevices, "not there: no-op");
});

test("withRule onto an extra destination's device merges them, at the main destination's level", () => {
  const next = withRule(twoDevices, "com.apple.Safari", "Safari", speakers);
  assert.deepEqual(
    next.rules[0].destinations.map((d) => [d.deviceUID, d.volume]),
    [["BuiltInSpeakerDevice", 0.4]],
  );
});

test("refOf names a destination for the API path", () => {
  assert.equal(refOf({ followsSystemDefault: true, volume: 1, muted: false, status: "active" }), "default");
  assert.deepEqual(refOf(state.rules[0].destinations[0]), { deviceUID: "earpods-uid" });
});

test("defaultFirst puts the default output on top and keeps the others in order", () => {
  const usb: Device = { uid: "usb", name: "Another", transport: "usb", isDefault: false };
  assert.deepEqual(
    defaultFirst([earpods, usb, speakers]).map((d) => d.name),
    ["MacBook Pro Speakers", "EarPods", "Another"],
  );
  assert.deepEqual(defaultFirst([earpods]), [earpods], "no default: unchanged");
});

test("deviceGauge shows the level, keeps it while muted, and names the device's roles", () => {
  assert.deepEqual(deviceGauge({ ...earpods, volume: 0.4, muted: false }), {
    fraction: 0.4,
    value: "40%",
    subtitle: undefined,
    tooltip: "EarPods",
    muted: false,
  });
  const muted = deviceGauge({ ...speakers, volume: 0.25, muted: true }, speakers.uid);
  assert.equal(muted.fraction, 0.25);
  assert.equal(muted.value, "Muted");
  assert.equal(muted.subtitle, "Default · Volume keys");
  assert.equal(muted.tooltip, "MacBook Pro Speakers: muted, unmutes at 25%");
  assert.equal(deviceGauge({ ...earpods, volume: 1 }, earpods.uid).subtitle, "Volume keys");
});

test("deviceGauge without a volume control has no ring and says why", () => {
  const gauge = deviceGauge({ uid: "lg", name: "LG Monitor", transport: "displayport", isDefault: false });
  assert.equal(gauge.fraction, undefined);
  assert.equal(gauge.value, "–");
  assert.equal(gauge.tooltip, "LG Monitor: no volume control, its level is set on the device itself");
});

test("withDevice replaces only that device", () => {
  const quieter = { ...earpods, volume: 0.3, muted: true };
  const next = withDevice(state, quieter);
  assert.deepEqual(next.devices, [quieter, speakers]);
  assert.deepEqual(state.devices, [earpods, speakers]); // not changed in place
});

test("playingFirst puts active rules on top and keeps the name order within each group", () => {
  const rule = (bundleId: string, status: Rule["status"]) => ({ ...state.rules[0], bundleId, status });
  const order = playingFirst([
    rule("a.music", "waiting-for-app"),
    rule("b.safari", "active"),
    rule("c.spotify", "device-missing"),
    rule("d.zoom", "active"),
  ]).map((r) => r.bundleId);
  assert.deepEqual(order, ["b.safari", "d.zoom", "a.music", "c.spotify"]);
});

test("overview counts apps, and routes per device, playing or not", () => {
  const destination = (deviceName: string, status: "active" | "waiting-for-app" | "device-missing") => ({
    deviceUID: deviceName.toLowerCase(),
    followsSystemDefault: false,
    deviceName,
    volume: 1,
    muted: false,
    status,
  });
  const rules: Rule[] = [
    {
      ...state.rules[0],
      appName: "Music",
      destinations: [destination("EarPods", "active"), destination("Speakers", "active")],
    },
    { ...state.rules[0], appName: "Zoom", destinations: [destination("Sony", "device-missing")] },
    { ...state.rules[0], appName: "Safari", destinations: [destination("EarPods", "waiting-for-app")] },
  ];
  assert.deepEqual(overview({ ...state, rules }), {
    appsRouted: 3,
    routes: 4,
    routesActive: 2,
    playing: ["Music → EarPods", "Music → Speakers"],
  });
  assert.deepEqual(overview({ ...state, rules: [] }), { appsRouted: 0, routes: 0, routesActive: 0, playing: [] });
});

test("pickable leaves hidden devices out unless they're the default or in use", () => {
  const lg: Device = { uid: "lg", name: "LG ULTRAGEAR", transport: "displayport", isDefault: false, isHidden: true };
  const hiddenDefault = { ...speakers, isHidden: true };
  assert.deepEqual(pickable([earpods, lg, hiddenDefault]), [earpods, hiddenDefault]);
  assert.deepEqual(pickable([earpods, lg], ["lg"]), [earpods, lg]);
  assert.deepEqual(pickable([earpods, lg], [undefined]), [earpods]);
});

test("withHidden marks the device and keeps hiddenDevices in step", () => {
  const hidden = withHidden(state, earpods.uid, "EarPods", true);
  assert.equal(hidden.devices.find((d) => d.uid === earpods.uid)?.isHidden, true);
  assert.deepEqual(hidden.hiddenDevices, [{ deviceUID: earpods.uid, deviceName: "EarPods", isConnected: true }]);
  assert.deepEqual(withHidden(hidden, earpods.uid, "EarPods", true).hiddenDevices, hidden.hiddenDevices); // once

  const gone = withHidden(hidden, "unplugged", "Old TV", true);
  assert.deepEqual(gone.hiddenDevices?.[1], { deviceUID: "unplugged", deviceName: "Old TV", isConnected: false });

  const shown = withHidden(gone, earpods.uid, "EarPods", false);
  assert.equal(shown.devices.find((d) => d.uid === earpods.uid)?.isHidden, false);
  assert.deepEqual(
    shown.hiddenDevices?.map((h) => h.deviceUID),
    ["unplugged"],
  );
});

test("withDeviceName renames the device everywhere the state names it by UID, trimmed; blank is macOS's name", () => {
  const withNames: State = {
    ...state,
    devices: [{ ...earpods, systemName: "EarPods" }, speakers],
    activeAudioDevice: { deviceUID: earpods.uid, deviceName: "EarPods", isConnected: true, volumeKeys: "active" },
    hiddenDevices: [{ deviceUID: earpods.uid, deviceName: "EarPods", isConnected: true }],
  };
  const renamed = withDeviceName(withNames, earpods.uid, "  Desk ");
  assert.equal(renamed.devices[0].name, "Desk");
  assert.equal(renamed.devices[0].systemName, "EarPods");
  assert.equal(renamed.activeAudioDevice?.deviceName, "Desk");
  assert.equal(renamed.hiddenDevices?.[0].deviceName, "Desk");
  assert.equal(renamed.devices[1], speakers); // others untouched
  assert.ok(isRenamed(renamed.devices[0]));

  for (const reset of [undefined, "   "]) {
    const back = withDeviceName(renamed, earpods.uid, reset);
    assert.equal(back.devices[0].name, "EarPods");
    assert.equal(back.activeAudioDevice?.deviceName, "EarPods");
    assert.ok(!isRenamed(back.devices[0]));
  }
  assert.equal(withDeviceName(withNames, "unplugged", "Desk"), withNames); // not listed: unchanged
  assert.ok(!isRenamed(earpods)); // a helper too old to send systemName
});

test("settingsToSync sends only the settings that differ, and nothing to a helper without settings", () => {
  const helper = { showVolumeHUD: true, volumeHUDPosition: "topRight" } as const;
  const off = { showVolumeHUD: false, volumeHUDPosition: "topRight" } as const;
  assert.deepEqual(settingsToSync(helper, off), { showVolumeHUD: false });
  assert.deepEqual(settingsToSync(helper, { showVolumeHUD: true, volumeHUDPosition: "topMiddle" }), {
    volumeHUDPosition: "topMiddle",
  });
  assert.deepEqual(settingsToSync(helper, { showVolumeHUD: false, volumeHUDPosition: "topLeft" }), {
    showVolumeHUD: false,
    volumeHUDPosition: "topLeft",
  });
  assert.equal(settingsToSync(helper, helper), undefined);
  assert.equal(settingsToSync(undefined, off), undefined);
});

test("settingsToSync leaves the position out for a helper older than it", () => {
  assert.equal(
    settingsToSync({ showVolumeHUD: true }, { showVolumeHUD: true, volumeHUDPosition: "topLeft" }),
    undefined,
  );
  assert.deepEqual(settingsToSync({ showVolumeHUD: true }, { showVolumeHUD: false, volumeHUDPosition: "topLeft" }), {
    showVolumeHUD: false,
  });
});
