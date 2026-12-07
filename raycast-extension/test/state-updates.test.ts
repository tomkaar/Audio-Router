import assert from "node:assert/strict";
import { test } from "node:test";

import type { Device, State } from "../src/api.ts";
import { findRule, withoutRule, withRule } from "../src/state-updates.ts";

const earpods: Device = { uid: "earpods-uid", name: "EarPods", transport: "usb", isDefault: false };
const speakers: Device = { uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", transport: "built-in", isDefault: true };

const state: State = {
  version: "0.1.0",
  permission: "granted",
  devices: [earpods, speakers],
  apps: [],
  rules: [
    { bundleId: "com.apple.Safari", appName: "Safari", deviceUID: "earpods-uid", deviceName: "EarPods", status: "active" },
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
  assert.equal(state.rules.length, 1, "the input state is not modified");
});

test("withRule replaces the device of an existing rule, whatever the spelling", () => {
  const next = withRule(state, "COM.APPLE.SAFARI", "", speakers);
  assert.equal(next.rules.length, 1);
  assert.deepEqual(next.rules[0], {
    bundleId: "com.apple.Safari", // saved spelling kept
    appName: "Safari", // empty name falls back to the saved one
    deviceUID: "BuiltInSpeakerDevice",
    deviceName: "MacBook Pro Speakers",
    status: "pending",
  });
});

test("withoutRule removes the rule, and is a no-op without one", () => {
  assert.equal(withoutRule(state, "com.apple.safari").rules.length, 0);
  assert.equal(withoutRule(state, "com.apple.Music"), state);
});

test("findRule matches case-insensitively", () => {
  assert.equal(findRule(state, "COM.APPLE.SAFARI")?.appName, "Safari");
  assert.equal(findRule(state, "com.apple.Music"), undefined);
});
