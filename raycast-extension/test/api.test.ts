// Tests for src/api.ts against a fake helper: a Node HTTP server on a temporary Unix socket.
// Run with `pnpm test` (plain `node --test`: Node strips the TypeScript types itself, no build step).

import assert from "node:assert/strict";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { afterEach, test } from "node:test";

import {
  ApiError,
  deleteActiveAudioDevice,
  deleteDestination,
  deleteRule,
  getState,
  HelperNotRunningError,
  putActiveAudioDevice,
  putDestination,
  putAppMute,
  putAppOutput,
  putAppVolume,
  putSystemVolume,
  putDeviceVolume,
  putDeviceName,
  deleteDeviceName,
  hideDevice,
  putSettings,
  showDevice,
  type State,
  subscribeToState,
} from "../src/api.ts";

interface Received {
  method?: string;
  url?: string;
  headers: http.IncomingHttpHeaders;
  body: string;
}

let server: http.Server | undefined;
let socketPath = "";

/** Starts a fake helper that records the request and answers with `status` and `body`. */
async function fakeHelper(status: number, body?: unknown): Promise<Received> {
  socketPath = path.join(os.tmpdir(), `ar-test-${process.pid}-${Math.random().toString(36).slice(2, 8)}.sock`);
  const received: Received = { headers: {}, body: "" };
  server = http.createServer((req, res) => {
    received.method = req.method;
    received.url = req.url;
    received.headers = req.headers;
    req.on("data", (chunk) => (received.body += chunk));
    req.on("end", () => {
      const text = body === undefined ? "" : JSON.stringify(body);
      res.writeHead(status, { "Content-Type": "application/json", "Content-Length": Buffer.byteLength(text) });
      res.end(text);
    });
  });
  await new Promise<void>((resolve) => server!.listen(socketPath, resolve));
  return received;
}

afterEach(async () => {
  await new Promise<void>((resolve) => (server ? server.close(() => resolve()) : resolve()));
  server = undefined;
  fs.rmSync(socketPath, { force: true });
});

const state: State = {
  version: "0.1.0",
  permission: "granted",
  devices: [{ uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", transport: "built-in", isDefault: true }],
  apps: [{ bundleId: "com.apple.Music", name: "Music", isPlaying: true }],
  rules: [],
};

test("getState sends GET /v1/state and returns the parsed body", async () => {
  const received = await fakeHelper(200, state);
  assert.deepEqual(await getState({ socketPath }), state);
  assert.equal(received.method, "GET");
  assert.equal(received.url, "/v1/state");
});

test("putAppOutput sends JSON with Content-Length (never chunked) to an encoded path", async () => {
  const rule = { bundleId: "com.apple.Music", deviceUID: "X", status: "active" };
  const received = await fakeHelper(200, rule);
  const body = { device: "X", add: true, appName: "Music" };

  assert.deepEqual(await putAppOutput("com.apple.Music", body, { socketPath }), rule);
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/rules/com.apple.Music/output");
  assert.deepEqual(JSON.parse(received.body), body);
  assert.equal(received.headers["content-length"], String(Buffer.byteLength(received.body)));
  assert.equal(received.headers["transfer-encoding"], undefined);
});

test("putAppVolume sends PUT /v1/rules/{bundleId}/volume with only what's given", async () => {
  const received = await fakeHelper(200, { bundleId: "com.apple.Music", volume: 0.4, status: "active" });
  await putAppVolume("com.apple.Music", { volume: 0.4, device: "default" }, { socketPath });
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/rules/com.apple.Music/volume");
  assert.deepEqual(JSON.parse(received.body), { volume: 0.4, device: "default" });
});

test("putAppMute sends PUT /v1/rules/{bundleId}/mute", async () => {
  const received = await fakeHelper(200, { bundleId: "com.apple.Music", muted: true, status: "active" });
  await putAppMute("com.apple.Music", { muted: true, createRule: true, appName: "Music" }, { socketPath });
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/rules/com.apple.Music/mute");
  assert.deepEqual(JSON.parse(received.body), { muted: true, createRule: true, appName: "Music" });
});

test("putSystemVolume sends PUT /v1/system-volume with only what's given", async () => {
  const received = await fakeHelper(200, { deviceUID: "spk", deviceName: "Speakers", volume: 0.3, muted: false });
  const result = await putSystemVolume({ volume: 0.3 }, { socketPath });
  assert.equal(result.volume, 0.3);
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/system-volume");
  assert.deepEqual(JSON.parse(received.body), { volume: 0.3 });
});

test("a volume can ask to unmute too", async () => {
  const received = await fakeHelper(200, { deviceUID: "spk", deviceName: "Speakers", volume: 0.3, muted: false });
  await putSystemVolume({ volume: 0.3, unmute: true }, { socketPath });
  assert.deepEqual(JSON.parse(received.body), { volume: 0.3, unmute: true });
});

test("putDeviceVolume sends PUT /v1/devices/{uid}/volume with the UID encoded", async () => {
  const uid = "AppleUSBAudioEngine:Apple, Inc.:EarPods:1";
  const device = { uid, name: "EarPods", transport: "usb", isDefault: false, volume: 0.3, muted: true };
  const received = await fakeHelper(200, device);
  assert.deepEqual(await putDeviceVolume(uid, { muted: true }, { socketPath }), device);
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/devices/AppleUSBAudioEngine%3AApple%2C%20Inc.%3AEarPods%3A1/volume");
  assert.deepEqual(JSON.parse(received.body), { muted: true });
});

test("putDeviceName sends PUT /v1/devices/{uid}/name with the name", async () => {
  const uid = "AppleUSBAudioEngine:Apple, Inc.:EarPods:1";
  const device = { uid, name: "Desk", systemName: "EarPods", transport: "usb", isDefault: false };
  const received = await fakeHelper(200, device);
  assert.deepEqual(await putDeviceName(uid, "Desk", { socketPath }), device);
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/devices/AppleUSBAudioEngine%3AApple%2C%20Inc.%3AEarPods%3A1/name");
  assert.deepEqual(JSON.parse(received.body), { name: "Desk" });
});

test("deleteDeviceName sends DELETE /v1/devices/{uid}/name and resolves on 204", async () => {
  const received = await fakeHelper(204);
  assert.equal(await deleteDeviceName("LG, Inc.:1", { socketPath }), undefined);
  assert.equal(received.method, "DELETE");
  assert.equal(received.url, "/v1/devices/LG%2C%20Inc.%3A1/name");
});

// One fake helper per test: afterEach closes it, so a second one in the same test would keep the run open.
test("hideDevice sends PUT /v1/hidden-devices/{uid} with the UID encoded", async () => {
  const hidden = { deviceUID: "LG, Inc.:1", deviceName: "LG", isConnected: true };
  const received = await fakeHelper(200, hidden);
  assert.deepEqual(await hideDevice("LG, Inc.:1", { socketPath }), hidden);
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/hidden-devices/LG%2C%20Inc.%3A1");
});

test("showDevice sends DELETE /v1/hidden-devices/{uid} and resolves on 204", async () => {
  const received = await fakeHelper(204);
  assert.equal(await showDevice("LG, Inc.:1", { socketPath }), undefined);
  assert.equal(received.method, "DELETE");
  assert.equal(received.url, "/v1/hidden-devices/LG%2C%20Inc.%3A1");
});

test("putSettings sends PUT /v1/settings with only what's given", async () => {
  const received = await fakeHelper(200, { showVolumeHUD: false });
  assert.deepEqual(await putSettings({ showVolumeHUD: false }, { socketPath }), { showVolumeHUD: false });
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/settings");
  assert.deepEqual(JSON.parse(received.body), { showVolumeHUD: false });
});

test("putActiveAudioDevice sends PUT /v1/active-device with the UID", async () => {
  const active = { deviceUID: "earpods", deviceName: "EarPods", isConnected: true };
  const received = await fakeHelper(200, active);
  assert.deepEqual(await putActiveAudioDevice("earpods", { socketPath }), active);
  assert.equal(received.method, "PUT");
  assert.equal(received.url, "/v1/active-device");
  assert.deepEqual(JSON.parse(received.body), { deviceUID: "earpods" });
});

test("deleteActiveAudioDevice sends DELETE /v1/active-device and resolves on 204", async () => {
  const received = await fakeHelper(204);
  assert.equal(await deleteActiveAudioDevice({ socketPath }), undefined);
  assert.equal(received.method, "DELETE");
  assert.equal(received.url, "/v1/active-device");
});

test("bundle IDs are percent-encoded in the path", async () => {
  const received = await fakeHelper(204);
  await deleteRule("odd id/x", { socketPath });
  assert.equal(received.url, "/v1/rules/odd%20id%2Fx");
});

test("putDestination encodes the device UID (colons, commas, spaces) and sends the level", async () => {
  const received = await fakeHelper(200, { bundleId: "com.apple.Music" });
  await putDestination(
    "com.apple.Music",
    { deviceUID: "AppleUSBAudioEngine:Apple, Inc.:EarPods:1" },
    { volume: 0.5 },
    {
      socketPath,
    },
  );
  assert.equal(received.method, "PUT");
  assert.equal(
    received.url,
    "/v1/rules/com.apple.Music/destinations/AppleUSBAudioEngine%3AApple%2C%20Inc.%3AEarPods%3A1",
  );
  assert.deepEqual(JSON.parse(received.body), { volume: 0.5 });
});

test("putDestination to the default sends an empty object by default; deleteDestination resolves on 204", async () => {
  const put = await fakeHelper(200, { bundleId: "com.apple.Music" });
  await putDestination("com.apple.Music", "default", undefined, { socketPath });
  assert.equal(put.url, "/v1/rules/com.apple.Music/destinations/default");
  assert.equal(put.body, "{}");
  await new Promise<void>((resolve) => server!.close(() => resolve()));

  const del = await fakeHelper(204);
  assert.equal(
    await deleteDestination("com.apple.Music", { deviceUID: "BuiltInSpeakerDevice" }, { socketPath }),
    undefined,
  );
  assert.equal(del.method, "DELETE");
  assert.equal(del.url, "/v1/rules/com.apple.Music/destinations/BuiltInSpeakerDevice");
});

test("deleteRule resolves on 204 with no body", async () => {
  const received = await fakeHelper(204);
  assert.equal(await deleteRule("com.apple.Music", { socketPath }), undefined);
  assert.equal(received.method, "DELETE");
});

test("an error envelope becomes an ApiError with status, code and message", async () => {
  await fakeHelper(400, { error: { code: "device_not_found", message: "No connected output device with UID X" } });
  await assert.rejects(putAppOutput("com.apple.Music", { device: "X" }, { socketPath }), (error: unknown) => {
    assert.ok(error instanceof ApiError);
    assert.equal(error.status, 400);
    assert.equal(error.code, "device_not_found");
    assert.equal(error.message, "No connected output device with UID X");
    return true;
  });
});

test("no socket file means the helper isn't running", async () => {
  const missing = path.join(os.tmpdir(), "ar-test-missing.sock");
  await assert.rejects(getState({ socketPath: missing }), HelperNotRunningError);
});

test("a stale socket file (nobody listening) also means not running", async () => {
  socketPath = path.join(os.tmpdir(), `ar-test-stale-${process.pid}.sock`);
  fs.writeFileSync(socketPath, "");
  await assert.rejects(getState({ socketPath }), HelperNotRunningError);
});

test("a helper that never answers times out", async () => {
  socketPath = path.join(os.tmpdir(), `ar-test-hang-${process.pid}.sock`);
  server = http.createServer(() => {
    /* never respond */
  });
  await new Promise<void>((resolve) => server!.listen(socketPath, resolve));
  await assert.rejects(getState({ socketPath, timeoutMs: 100 }), /didn't answer in time/);
  server.closeAllConnections();
});

// MARK: - subscribeToState

/** Polls until `condition` holds (or fails the test after `ms`). */
async function waitFor(condition: () => boolean, ms = 2000): Promise<void> {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error("timed out waiting");
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

/** A fake helper whose /v1/events sends one state per connection (version = connection number), then waits. */
async function streamingHelper(at?: string): Promise<{ open: http.ServerResponse[] }> {
  socketPath = at ?? path.join(os.tmpdir(), `ar-sse-${process.pid}-${Math.random().toString(36).slice(2, 8)}.sock`);
  let count = 0;
  const open: http.ServerResponse[] = [];
  server = http.createServer((req, res) => {
    assert.equal(req.url, "/v1/events");
    count += 1;
    res.writeHead(200, { "Content-Type": "text/event-stream", Connection: "close" });
    res.write(`event: state\ndata: ${JSON.stringify({ ...state, version: String(count) })}\n\n`);
    res.write(": keep-alive\n\n");
    open.push(res);
  });
  await new Promise<void>((resolve) => server!.listen(socketPath, resolve));
  return { open };
}

test("subscribeToState delivers each state, and reconnects when the stream ends", async () => {
  const helper = await streamingHelper();
  const versions: string[] = [];
  const subscription = subscribeToState((s) => versions.push(s.version), { socketPath, retryMs: 20 });
  try {
    await waitFor(() => versions.length === 1);
    helper.open[0].end(); // the helper closes the stream (e.g. it quit and came back)
    await waitFor(() => versions.length === 2);
    assert.deepEqual(versions, ["1", "2"]); // the keep-alive comment produced nothing
  } finally {
    subscription.close();
    server!.closeAllConnections();
  }
});

test("subscribeToState waits for a helper that isn't running yet", async () => {
  const late = path.join(os.tmpdir(), `ar-sse-late-${process.pid}.sock`);
  fs.rmSync(late, { force: true });
  const versions: string[] = [];
  const subscription = subscribeToState((s) => versions.push(s.version), {
    socketPath: late,
    retryMs: 20,
    maxRetryMs: 40,
  });
  try {
    await new Promise((resolve) => setTimeout(resolve, 80)); // a few attempts fail with ENOENT
    assert.equal(versions.length, 0);
    await streamingHelper(late); // Arlowe Audio Router starts
    await waitFor(() => versions.length === 1);
  } finally {
    subscription.close();
    server?.closeAllConnections();
  }
});

test("close() hangs up and stops reconnecting", async () => {
  const helper = await streamingHelper();
  let received = 0;
  const subscription = subscribeToState(() => (received += 1), { socketPath, retryMs: 10 });
  await waitFor(() => received === 1);
  const closed = new Promise<void>((resolve) => helper.open[0].on("close", () => resolve()));
  subscription.close();
  await closed; // the helper sees the client go
  await new Promise((resolve) => setTimeout(resolve, 60));
  assert.equal(helper.open.length, 1); // no reconnect after close
});
