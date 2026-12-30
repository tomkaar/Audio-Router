// Client for the Arlowe Audio Router helper's socket API. The contract is web/openapi.yaml; the types below follow its schemas.
//
// Deliberately imports only Node built-ins (no @raycast/api), so `node --test` can exercise it against a fake server
// without Raycast. Plain TypeScript only (no enums, no parameter properties): Node runs the tests by stripping types.

import { execFile } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";

// MARK: - Types (web/openapi.yaml ▸ components.schemas)

export type Permission = "granted" | "denied" | "notDetermined" | "unknown";
export type RuleStatus = "active" | "waiting-for-app" | "device-missing" | "no-permission" | "error" | "pending";
/** "same-device": resolves to a device an earlier destination already plays the app on, so it isn't played twice. */
export type DestinationStatus = RuleStatus | "same-device";
export type Transport =
  | "built-in"
  | "usb"
  | "bluetooth"
  | "bluetooth-le"
  | "hdmi"
  | "displayport"
  | "airplay"
  | "thunderbolt"
  | "virtual"
  | "aggregate"
  | "other";

export interface Device {
  uid: string;
  /** The name to show: the one given to the device in Arlowe Audio Router, else macOS's. */
  name: string;
  /** macOS's name for the device (the same as `name` unless it was renamed). Absent from a helper older than renaming. */
  systemName?: string;
  transport: Transport;
  isDefault: boolean;
  /** The device's own volume, 0…1; absent without a volume control (often HDMI/DisplayPort). */
  volume?: number;
  /** The device's own mute; absent if it can't mute. */
  muted?: boolean;
  /**
   * Hidden from the device pickers (also in `State.hiddenDevices`). Leave it out of lists to pick from, not out of
   * what already uses it. Absent from a helper older than hidden devices: treat as false.
   */
  isHidden?: boolean;
}

/** A device hidden from the pickers, connected or not. */
export interface HiddenDevice {
  deviceUID: string;
  /** The connected device's name, or the remembered one while it's unplugged. */
  deviceName?: string;
  isConnected: boolean;
}

export interface App {
  bundleId: string;
  name: string;
  isPlaying: boolean;
}

/**
 * One app's rule. The flat device/volume/mute fields are its **main** destination's (the first of `destinations`), as
 * before a rule could play on several devices.
 */
export interface Rule {
  bundleId: string;
  appName?: string;
  /** The main destination's fixed device; absent when it follows the system default. */
  deviceUID?: string;
  followsSystemDefault: boolean;
  /** Where it routes (for a default-following rule: the current default); remembered while unplugged, else absent. */
  deviceName?: string;
  /** 0…1 (1 = unchanged). Perceptual: 0.5 sounds about half as loud. Kept while muted. */
  volume: number;
  /** Silenced; independent of `volume`, so unmuting brings the same level back. */
  muted: boolean;
  status: RuleStatus;
  error?: string;
  /** Every device the app plays on, main first. Always at least one. */
  destinations: Destination[];
}

/** One device a rule plays its app on, with its own level and status. */
export interface Destination {
  /** The fixed device; absent when it follows the system default. */
  deviceUID?: string;
  followsSystemDefault: boolean;
  /** Where it plays (the current default, for the default); remembered while unplugged, else absent. */
  deviceName?: string;
  volume: number;
  muted: boolean;
  status: DestinationStatus;
  error?: string;
}

/** Names a destination in the API path: a device by UID, or the system default. */
export type DestinationRef = { deviceUID: string } | "default";

/** Both optional: what's left out keeps its value; a new destination starts at full volume, unmuted. */
export interface PutDestinationBody {
  volume?: number;
  muted?: boolean;
}

/** The default output's own volume and mute: what the macOS slider and volume keys change. */
export interface SystemVolume {
  deviceUID: string;
  deviceName: string;
  /** 0…1; absent if the device has no volume control (often HDMI/DisplayPort). */
  volume?: number;
  /** Absent if the device can't mute. */
  muted?: boolean;
}

/** The device the volume keys control instead of the default output. */
export interface ActiveAudioDevice {
  deviceUID: string;
  /** The connected device's name, or the remembered one while it's unplugged. */
  deviceName?: string;
  /** False while unplugged: the keys then work as usual until it's back. */
  isConnected: boolean;
  /** The device's own volume, 0…1. Absent while unplugged or without a volume control. */
  volume?: number;
  /** Absent while unplugged or if the device can't mute. */
  muted?: boolean;
  /** Whether Arlowe Audio Router has the volume keys, or why not. */
  volumeKeys: VolumeKeysStatus;
}

/** "needs-accessibility": not granted, the keys still change the default output. "tap-failed": granted, but macOS
 * refused the tap (usually a stale grant: remove Arlowe Audio Router from the Accessibility list and add it again). */
export type VolumeKeysStatus = "active" | "needs-accessibility" | "tap-failed";

export interface State {
  version: string;
  permission: Permission;
  devices: Device[];
  apps: App[];
  rules: Rule[];
  /** Absent if there's no default output. */
  systemVolume?: SystemVolume;
  /** Absent when not set: the volume keys do what macOS does. */
  activeAudioDevice?: ActiveAudioDevice;
  /** Every hidden device, connected or not, in the order hidden. Absent from a helper older than hidden devices. */
  hiddenDevices?: HiddenDevice[];
  /** The helper's preferences, saved in settings.json. Absent from a helper older than settings. */
  settings?: Settings;
}

export interface Settings {
  /** Arlowe Audio Router's own volume overlay for the volume keys it takes. */
  showVolumeHUD: boolean;
  /** Where that overlay shows. Absent from helpers older than the setting. */
  volumeHUDPosition?: VolumeHUDPosition;
}

/** Along the top of the screen with the mouse, under the menu bar. */
export type VolumeHUDPosition = "topLeft" | "topMiddle" | "topRight";

/** What's left out keeps its value. */
export interface PutSettingsBody {
  showVolumeHUD?: boolean;
  volumeHUDPosition?: VolumeHUDPosition;
}

/** Where an app plays. An app without a rule gets one. */
export interface PutAppOutputBody {
  /** A connected device's UID, or "default" to follow the system default. */
  device: string;
  /** Also there: the other devices stay. Left out: only there. */
  add?: boolean;
  /** Remembered for when the app isn't running, if the rule has no name yet. */
  appName?: string;
}

/** The app's volume, 0…1; out of range is refused (`invalid_volume`). Also unmutes the app where it's set. */
export interface PutAppVolumeBody {
  volume: number;
  /** One of the devices the app plays on: a UID, or "default". Needed when it plays on several. */
  device?: string;
  /** For an app without a rule: make one that follows the system default. */
  createRule?: boolean;
  /** The new rule's name. */
  appName?: string;
}

/** Mutes or unmutes the app on every device it plays on. */
export interface PutAppMuteBody {
  muted: boolean;
  /** For an app without a rule: make one that follows the system default. */
  createRule?: boolean;
  /** The new rule's name. */
  appName?: string;
}

/** An output's own level: the default output's, or any connected device's. What's left out keeps its value. */
export interface PutOutputVolumeBody {
  volume?: number;
  muted?: boolean;
  /** With a volume: also unmute if it's muted. Fine for a device that can't mute, which would refuse `muted: false`. */
  unmute?: boolean;
}

// MARK: - Errors

/** The helper isn't running: no socket file (ENOENT) or nobody listening on it (ECONNREFUSED, a stale file). */
export class HelperNotRunningError extends Error {
  constructor(cause?: unknown) {
    super("Arlowe Audio Router isn't running", { cause });
    this.name = "HelperNotRunningError";
  }
}

/** The helper answered with an error (web/content/docs/api/index.mdx ▸ Errors). `code` is stable; `message` is fit to show. */
export class ApiError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
  }
}

// MARK: - Requests

export const HELPER_BUNDLE_ID = "com.tommyk.Arlowe";
export const DEFAULT_SOCKET_PATH = path.join(os.homedir(), "Library", "Application Support", "Arlowe", "ctl.sock");

export interface ClientOptions {
  /** Defaults to the helper's socket. Tests point this at a fake server. */
  socketPath?: string;
  /** Give up after this long. The helper answers in a few milliseconds; this only guards against a hung one. */
  timeoutMs?: number;
}

export function getState(options: ClientOptions = {}): Promise<State> {
  return request<State>("GET", "/v1/state", undefined, options);
}

/** Plays an app on a device, or with `add` also on it. Resolves with the whole rule, with its status. */
export function putAppOutput(bundleId: string, body: PutAppOutputBody, options: ClientOptions = {}): Promise<Rule> {
  return request<Rule>("PUT", `/v1/rules/${encodeURIComponent(bundleId)}/output`, body, options);
}

/** Sets an app's volume on one of its devices, and unmutes it there. */
export function putAppVolume(bundleId: string, body: PutAppVolumeBody, options: ClientOptions = {}): Promise<Rule> {
  return request<Rule>("PUT", `/v1/rules/${encodeURIComponent(bundleId)}/volume`, body, options);
}

/** Mutes or unmutes an app everywhere it plays. For one of its devices: `putDestination`. */
export function putAppMute(bundleId: string, body: PutAppMuteBody, options: ClientOptions = {}): Promise<Rule> {
  return request<Rule>("PUT", `/v1/rules/${encodeURIComponent(bundleId)}/mute`, body, options);
}

export async function deleteRule(bundleId: string, options: ClientOptions = {}): Promise<void> {
  await request<undefined>("DELETE", `/v1/rules/${encodeURIComponent(bundleId)}`, undefined, options);
}

/**
 * Changes a routed app's volume and/or mute on one of its devices, the main one included; what's left out keeps its
 * value. (To add a device: `putAppOutput`.) The rule must exist (`rule_not_found` otherwise).
 */
export function putDestination(
  bundleId: string,
  destination: DestinationRef,
  body: PutDestinationBody = {},
  options: ClientOptions = {},
): Promise<Rule> {
  return request<Rule>("PUT", destinationPath(bundleId, destination), body, options);
}

/** Stops playing the app on that device; the others play on. Removing the last one removes the rule. */
export async function deleteDestination(
  bundleId: string,
  destination: DestinationRef,
  options: ClientOptions = {},
): Promise<void> {
  await request<undefined>("DELETE", destinationPath(bundleId, destination), undefined, options);
}

/** How a request body names a destination: the device's UID, or "default". */
export function deviceParam(destination: DestinationRef): string {
  return destination === "default" ? "default" : destination.deviceUID;
}

/** UIDs have colons, commas and spaces ("AppleUSBAudioEngine:Apple, Inc.:EarPods:…"): always encoded. */
function destinationPath(bundleId: string, destination: DestinationRef): string {
  return `/v1/rules/${encodeURIComponent(bundleId)}/destinations/${encodeURIComponent(deviceParam(destination))}`;
}

export function putSystemVolume(body: PutOutputVolumeBody, options: ClientOptions = {}): Promise<SystemVolume> {
  return request<SystemVolume>("PUT", "/v1/system-volume", body, options);
}

/**
 * Sets any connected output device's own volume and/or mute, default or not. Resolves with the device as `devices[]`
 * lists it, with its new level.
 */
export function putDeviceVolume(
  deviceUID: string,
  body: PutOutputVolumeBody,
  options: ClientOptions = {},
): Promise<Device> {
  return request<Device>("PUT", `/v1/devices/${encodeURIComponent(deviceUID)}/volume`, body, options);
}

/** The longest name `putDeviceName` takes (the helper refuses longer ones with `invalid_name`). */
export const MAX_DEVICE_NAME_LENGTH = 100;

/**
 * Gives a connected device Arlowe Audio Router's own name, shown everywhere instead of macOS's. Trimmed by the helper; blank,
 * or macOS's own name, goes back to macOS's. Resolves with the device as `devices[]` lists it.
 */
export function putDeviceName(deviceUID: string, name: string, options: ClientOptions = {}): Promise<Device> {
  return request<Device>("PUT", `/v1/devices/${encodeURIComponent(deviceUID)}/name`, { name }, options);
}

/** Back to macOS's name. Any UID; fine to call for a device that isn't renamed. */
export async function deleteDeviceName(deviceUID: string, options: ClientOptions = {}): Promise<void> {
  await request<undefined>("DELETE", `/v1/devices/${encodeURIComponent(deviceUID)}/name`, undefined, options);
}

/** Makes the volume keys control this (connected) device instead of the default output. */
export function putActiveAudioDevice(deviceUID: string, options: ClientOptions = {}): Promise<ActiveAudioDevice> {
  return request<ActiveAudioDevice>("PUT", "/v1/active-device", { deviceUID }, options);
}

/** Back to normal: the volume keys control the default output. Fine to call when none is set. */
export async function deleteActiveAudioDevice(options: ClientOptions = {}): Promise<void> {
  await request<undefined>("DELETE", "/v1/active-device", undefined, options);
}

/** Changes the helper's preferences; resolves with all of them. */
export function putSettings(body: PutSettingsBody, options: ClientOptions = {}): Promise<Settings> {
  return request<Settings>("PUT", "/v1/settings", body, options);
}

/** Leaves a device out of the device pickers (saved by the helper). Any UID; hiding it again changes nothing. */
export function hideDevice(deviceUID: string, options: ClientOptions = {}): Promise<HiddenDevice> {
  return request<HiddenDevice>("PUT", `/v1/hidden-devices/${encodeURIComponent(deviceUID)}`, undefined, options);
}

/** Shows a hidden device in the pickers again. Fine to call for one that isn't hidden. */
export async function showDevice(deviceUID: string, options: ClientOptions = {}): Promise<void> {
  await request<undefined>("DELETE", `/v1/hidden-devices/${encodeURIComponent(deviceUID)}`, undefined, options);
}

/** Where scripts/install.sh puts the helper. */
export const INSTALLED_APP_PATH = "/Applications/Arlowe.app";

/**
 * Launches the helper, then waits until its socket answers. The socket opens last in the helper's startup, so once
 * it answers, routes are already in place.
 *
 * Prefers the installed copy: development builds share the bundle ID, and `open -b` would pick any of them. Without
 * an installed copy, `open -b` lets LaunchServices find one.
 */
export async function startHelper(options: ClientOptions & { waitMs?: number } = {}): Promise<State> {
  const args = fs.existsSync(INSTALLED_APP_PATH) ? [INSTALLED_APP_PATH] : ["-b", HELPER_BUNDLE_ID];
  await new Promise<void>((resolve, reject) => {
    execFile("open", args, (error) =>
      error
        ? reject(new Error(`Couldn't launch Arlowe Audio Router. Install it with scripts/install.sh in the repo.`))
        : resolve(),
    );
  });

  const deadline = Date.now() + (options.waitMs ?? 5000);
  for (;;) {
    try {
      return await getState(options);
    } catch (error) {
      if (!(error instanceof HelperNotRunningError) || Date.now() > deadline) throw error;
      await new Promise((resolve) => setTimeout(resolve, 150));
    }
  }
}

// MARK: - Live state (Server-Sent Events)

export interface StateSubscription {
  /** Stops listening and hangs up. */
  close(): void;
}

export interface SubscribeOptions extends ClientOptions {
  /** Delay before the first reconnect; doubles up to `maxRetryMs`, back to this after a good connection. */
  retryMs?: number;
  maxRetryMs?: number;
  /** No bytes for this long (the helper sends a keep-alive every 15 s) → the connection is dead: reconnect. */
  idleTimeoutMs?: number;
}

/**
 * Listens to `GET /v1/events` and calls `onState` with every state the helper sends: at once on connect, then after
 * each change. Reconnects by itself when the connection drops or the helper isn't running (yet), backing off up to
 * a few seconds, so starting Arlowe Audio Router while the list is open brings it to life.
 */
export function subscribeToState(onState: (state: State) => void, options: SubscribeOptions = {}): StateSubscription {
  const firstRetry = options.retryMs ?? 500;
  const maxRetry = options.maxRetryMs ?? 5000;
  let retry = firstRetry;
  let closed = false;
  let current: http.ClientRequest | undefined;
  let timer: NodeJS.Timeout | undefined;

  const reconnectLater = () => {
    if (closed || timer) return;
    timer = setTimeout(() => {
      timer = undefined;
      connect();
    }, retry);
    retry = Math.min(retry * 2, maxRetry);
  };

  const connect = () => {
    if (closed) return;
    const parser = new SSEParser();
    const req = http.request(
      {
        socketPath: options.socketPath ?? DEFAULT_SOCKET_PATH,
        path: "/v1/events",
        method: "GET",
        headers: { Accept: "text/event-stream" },
      },
      (res) => {
        if (res.statusCode !== 200) {
          res.resume();
          res.on("end", reconnectLater);
          return;
        }
        res.setEncoding("utf8");
        res.on("data", (chunk: string) => {
          for (const event of parser.push(chunk)) {
            if (event.event !== "state") continue; // future event types: ignore, as web/content/docs/api/index.mdx ▸ Versioning asks
            try {
              onState(JSON.parse(event.data) as State);
              retry = firstRetry; // a good connection: next drop retries quickly again
            } catch {
              // a malformed event: skip it, the next one is a complete state anyway
            }
          }
        });
        res.on("end", reconnectLater); // the helper quit (or closed the stream)
        res.on("error", reconnectLater);
      },
    );
    // Socket idle (no event, no keep-alive) → treat as dead. Not a request timeout: a stream is meant to stay open.
    req.setTimeout(options.idleTimeoutMs ?? 45_000, () => req.destroy(new Error("event stream idle")));
    req.on("error", reconnectLater); // ENOENT/ECONNREFUSED while the helper isn't running, or the idle timeout
    req.end();
    current = req;
  };

  connect();
  return {
    close() {
      closed = true;
      if (timer) clearTimeout(timer);
      current?.destroy();
    },
  };
}

export interface ServerSentEvent {
  /** "message" when the event has no `event:` line, as the spec says. */
  event: string;
  data: string;
}

/**
 * Parses Server-Sent Events from text arriving in any chunks. The format
 * (https://html.spec.whatwg.org/multipage/server-sent-events.html): a blank line ends an event; "field: value" lines,
 * of which only `event` and `data` matter here; several data lines join with "\n"; lines starting with ':' are
 * comments (Arlowe Audio Router's keep-alives). Lines may end with \n or \r\n.
 */
export class SSEParser {
  private buffer = "";

  /** Feeds a chunk; returns the events it completed. A partial event waits for the next chunk. */
  push(chunk: string): ServerSentEvent[] {
    this.buffer += chunk;
    const events: ServerSentEvent[] = [];
    let end: number;
    // An event ends at a blank line: two line breaks in a row.
    while ((end = this.findEventEnd()) >= 0) {
      const block = this.buffer.slice(0, end);
      this.buffer = this.buffer.slice(end).replace(/^(\r?\n){2}/, "");
      const event = parseBlock(block);
      if (event) events.push(event);
    }
    return events;
  }

  private findEventEnd(): number {
    const match = /\r?\n\r?\n/.exec(this.buffer);
    return match ? match.index : -1;
  }
}

/** One event's lines → the event, or undefined if it had no data (a comment-only block, like a keep-alive). */
function parseBlock(block: string): ServerSentEvent | undefined {
  let event = "message";
  const data: string[] = [];
  for (const line of block.split(/\r?\n/)) {
    if (line === "" || line.startsWith(":")) continue;
    const colon = line.indexOf(":");
    const field = colon < 0 ? line : line.slice(0, colon);
    let value = colon < 0 ? "" : line.slice(colon + 1);
    if (value.startsWith(" ")) value = value.slice(1);
    if (field === "event") event = value;
    else if (field === "data") data.push(value);
  }
  return data.length > 0 ? { event, data: data.join("\n") } : undefined;
}

/**
 * One HTTP request over the Unix socket. Resolves with the parsed JSON body (undefined for 204), rejects with
 * `HelperNotRunningError`, `ApiError`, or a plain `Error` for anything unexpected.
 */
function request<T>(method: string, urlPath: string, body: unknown, options: ClientOptions): Promise<T> {
  const payload = body === undefined ? undefined : JSON.stringify(body);

  return new Promise<T>((resolve, reject) => {
    const req = http.request(
      {
        socketPath: options.socketPath ?? DEFAULT_SOCKET_PATH,
        path: urlPath,
        method,
        // Content-Length, never chunked: the helper refuses Transfer-Encoding (web/content/docs/api/index.mdx ▸ Conventions).
        headers: payload
          ? { "Content-Type": "application/json", "Content-Length": Buffer.byteLength(payload) }
          : undefined,
        timeout: options.timeoutMs ?? 3000,
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on("data", (chunk: Buffer) => chunks.push(chunk));
        res.on("error", reject);
        res.on("end", () => {
          const status = res.statusCode ?? 0;
          const text = Buffer.concat(chunks).toString("utf8");
          let json: unknown;
          try {
            json = text ? JSON.parse(text) : undefined;
          } catch {
            reject(new Error(`Arlowe Audio Router sent invalid JSON (${status}): ${text.slice(0, 200)}`));
            return;
          }

          if (status >= 200 && status < 300) {
            resolve(json as T);
          } else {
            const detail = (json as { error?: { code?: string; message?: string } } | undefined)?.error;
            reject(new ApiError(status, detail?.code ?? "unknown", detail?.message ?? `HTTP ${status}`));
          }
        });
      },
    );

    req.on("timeout", () => req.destroy(new Error("Arlowe Audio Router didn't answer in time")));
    req.on("error", (error: NodeJS.ErrnoException) => {
      const notRunning = error.code === "ENOENT" || error.code === "ECONNREFUSED" || error.code === "ENOTSOCK";
      reject(notRunning ? new HelperNotRunningError(error) : error);
    });
    req.end(payload);
  });
}
