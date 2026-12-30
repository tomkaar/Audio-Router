// Optimistic updates: how the list should look *before* the helper has answered, so a change shows up instantly.
// The helper's answer (and the refresh after it) replaces this guess with the real state a moment later.
//
// Pure functions on `State`, no Raycast imports, so `node --test` covers them (test/state-updates.test.ts).
// `import type` is erased entirely when Node strips types, so the extensionless path never has to resolve at runtime.

import type {
  Destination,
  DestinationRef,
  Device,
  PutSettingsBody,
  Rule,
  Settings,
  State,
  VolumeHUDPosition,
} from "./api";

/** Where a rule sends its app: a fixed device, or whatever the system default is. */
export type Output = Device | "system-default";

/**
 * The state with `bundleId`'s **main** destination routed to `output`: the rule is added, or its main device
 * replaced, marked "pending". The main destination keeps its level (as on the helper); a new rule starts at 100%.
 * Other destinations stay, except one already on `output`, which merges into the main one (as on the helper).
 */
export function withRule(state: State, bundleId: string, appName: string, output: Output): State {
  const existing = findRule(state, bundleId);
  const ref = refOfOutput(output);
  const main: Destination = {
    ...destinationOn(state, ref),
    volume: existing?.volume ?? 1,
    muted: existing?.muted ?? false,
  };
  const extras = (existing?.destinations ?? []).slice(1).filter((d) => !isSameDestination(d, ref));
  const rule = withMainFields({
    ...(existing ?? { bundleId, followsSystemDefault: false, volume: 1, muted: false }),
    bundleId: existing?.bundleId ?? bundleId, // keep the saved spelling, as the helper does
    appName: appName || existing?.appName,
    status: "pending",
    error: undefined, // an old error doesn't apply to the new route
    destinations: [main, ...extras],
  });
  return { ...state, rules: sortRules([...state.rules.filter((r) => r !== existing), rule]) };
}

/** The state with the main destination's volume and/or mute changed. Status untouched: neither interrupts a route. */
export function withChanges(state: State, bundleId: string, changes: { volume?: number; muted?: boolean }): State {
  const existing = findRule(state, bundleId);
  const main = existing?.destinations[0];
  if (!existing || !main) return state;
  return withDestination(state, bundleId, refOf(main), changes);
}

/** The state without a rule for `bundleId` (the app follows the system default again). */
export function withoutRule(state: State, bundleId: string): State {
  const existing = findRule(state, bundleId);
  return existing ? { ...state, rules: state.rules.filter((r) => r !== existing) } : state;
}

// MARK: - Destinations

/**
 * The state with the rule playing on `ref` too: an existing destination gets `changes` (status untouched, nothing
 * restarts), a new one is added at the end ("pending", full volume unless given). No-op without a rule: the helper
 * refuses that too.
 */
export function withDestination(
  state: State,
  bundleId: string,
  ref: DestinationRef,
  changes: { volume?: number; muted?: boolean } = {},
): State {
  const existing = findRule(state, bundleId);
  if (!existing) return state;
  const known = existing.destinations.some((d) => isSameDestination(d, ref));
  const destinations = known
    ? existing.destinations.map((d) => (isSameDestination(d, ref) ? { ...d, ...changes } : d))
    : [...existing.destinations, { ...destinationOn(state, ref), ...changes }];
  return replaceRule(state, existing, withMainFields({ ...existing, destinations }));
}

/**
 * The state with the rule no longer playing on `ref`. The next destination becomes main if the main one goes; the
 * last one going removes the rule (as on the helper).
 */
export function withoutDestination(state: State, bundleId: string, ref: DestinationRef): State {
  const existing = findRule(state, bundleId);
  if (!existing || !existing.destinations.some((d) => isSameDestination(d, ref))) return state;
  const destinations = existing.destinations.filter((d) => !isSameDestination(d, ref));
  if (destinations.length === 0) return withoutRule(state, bundleId);
  return replaceRule(state, existing, withMainFields({ ...existing, destinations }));
}

/** How the API path names a destination. */
export function refOf(destination: Destination): DestinationRef {
  return destination.followsSystemDefault || destination.deviceUID === undefined
    ? "default"
    : { deviceUID: destination.deviceUID };
}

export function refOfOutput(output: Output): DestinationRef {
  return output === "system-default" ? "default" : { deviceUID: output.uid };
}

export function isSameDestination(destination: Destination, ref: DestinationRef): boolean {
  return ref === "default" ? destination.followsSystemDefault : destination.deviceUID === ref.deviceUID;
}

/** A new destination as the helper would add it: full volume, unmuted, pending, named after its device right now. */
function destinationOn(state: State, ref: DestinationRef): Destination {
  const device =
    ref === "default" ? state.devices.find((d) => d.isDefault) : state.devices.find((d) => d.uid === ref.deviceUID);
  const destination: Destination = {
    deviceUID: ref === "default" ? undefined : ref.deviceUID,
    followsSystemDefault: ref === "default",
    deviceName: device?.name,
    volume: 1,
    muted: false,
    status: "pending",
  };
  return withoutUndefined(destination);
}

/** The rule's flat fields copied from its main destination, as the helper sends them. */
function withMainFields(rule: Rule): Rule {
  const main = rule.destinations[0];
  return withoutUndefined({
    ...rule,
    deviceUID: main.deviceUID,
    followsSystemDefault: main.followsSystemDefault,
    deviceName: main.deviceName,
    volume: main.volume,
    muted: main.muted,
  });
}

function replaceRule(state: State, old: Rule, rule: Rule): State {
  return { ...state, rules: state.rules.map((r) => (r === old ? rule : r)) };
}

/** Like the helper's JSON: optional fields are absent, never `undefined` (tests compare with deepEqual). */
function withoutUndefined<T extends object>(value: T): T {
  return Object.fromEntries(Object.entries(value).filter(([, v]) => v !== undefined)) as T;
}

/** Bundle IDs are case-insensitive, like on the helper side. */
export function findRule(state: State, bundleId: string): Rule | undefined {
  const key = bundleId.toLowerCase();
  return state.rules.find((rule) => rule.bundleId.toLowerCase() === key);
}

/** The helper's order: by app name (else bundle ID), case-insensitive. Plain `<`, like Swift's String comparison. */
export function sortRules(rules: Rule[]): Rule[] {
  const key = (rule: Rule) => (rule.appName ?? rule.bundleId).toLowerCase();
  return [...rules].sort((a, b) => (key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0));
}

// MARK: - Volume

/** The Volume ▸ submenu, loudest first. */
export const VOLUME_PRESETS = [1, 0.75, 0.5, 0.25, 0.1, 0];

/** How far one Louder/Quieter goes, in percent: the commands' ⌥→/⌥← and the widgets' actions. */
export const VOLUME_STEP_PERCENT = 5;

/**
 * One Louder/Quieter step: to the next multiple of the step in that direction, so 23% goes up to 25% (not 28%) and
 * down to 20%. Whole percents internally, so 0.1 + 0.2 floating-point noise can't creep in.
 */
export function stepVolume(volume: number, direction: "up" | "down"): number {
  const step = VOLUME_STEP_PERCENT;
  const percent = Math.round(volume * 100);
  const next = direction === "up" ? Math.floor(percent / step) * step + step : Math.ceil(percent / step) * step - step;
  return Math.min(100, Math.max(0, next)) / 100;
}

/** The state with the system volume and/or mute changed (no-op without a default output). */
export function withSystemVolume(state: State, changes: { volume?: number; muted?: boolean }): State {
  return state.systemVolume ? { ...state, systemVolume: { ...state.systemVolume, ...changes } } : state;
}

// MARK: - Active audio device

/**
 * The state with `device` as the active audio device, or none with undefined. Keeps the current `volumeKeys` status
 * (it depends on Accessibility, not on the device); a first pick guesses "active" until the helper answers.
 */
export function withActiveAudioDevice(state: State, device: Device | undefined): State {
  if (!device) {
    const rest = { ...state };
    delete rest.activeAudioDevice; // like the helper: absent, not undefined
    return rest;
  }
  const volumeKeys = state.activeAudioDevice?.volumeKeys ?? "active";
  return {
    ...state,
    activeAudioDevice: { deviceUID: device.uid, deviceName: device.name, isConnected: true, volumeKeys },
  };
}

/** The state with `device` replaced by a newer copy of it, such as the helper's answer to a volume change. */
export function withDevice(state: State, device: Device): State {
  return { ...state, devices: state.devices.map((d) => (d.uid === device.uid ? device : d)) };
}

/** Rules whose app is playing ("active") first, the others after; each group keeps its order (the helper's: by name). */
export function playingFirst(rules: Rule[]): Rule[] {
  return [...rules.filter((r) => r.status === "active"), ...rules.filter((r) => r.status !== "active")];
}

/** The numbers on the Overview widget. A route is one app on one device: a rule has one per destination. */
export interface Overview {
  appsRouted: number;
  routes: number;
  /** Routes playing right now (status "active"). */
  routesActive: number;
  /** "Music → EarPods", one per playing route, for the tooltip. */
  playing: string[];
}

export function overview(state: State): Overview {
  const routes = state.rules.flatMap((rule) => rule.destinations.map((destination) => ({ rule, destination })));
  const active = routes.filter(({ destination }) => destination.status === "active");
  return {
    appsRouted: state.rules.length,
    routes: routes.length,
    routesActive: active.length,
    playing: active.map(
      ({ rule, destination }) =>
        `${rule.appName ?? rule.bundleId} → ${destination.deviceName ?? destination.deviceUID ?? "default"}`,
    ),
  };
}

/**
 * The devices to pick from: hidden ones left out, except where they're in use. The default output always stays (it's
 * what plays everything else), and so does every UID in `inUse` (the active audio device, an app's devices).
 */
export function pickable(devices: Device[], inUse: (string | undefined)[] = []): Device[] {
  return devices.filter((d) => !d.isHidden || d.isDefault || inUse.includes(d.uid));
}

/** The state with a device hidden or shown, as the helper will save it: `devices[].isHidden` and `hiddenDevices`. */
export function withHidden(state: State, deviceUID: string, deviceName: string | undefined, hidden: boolean): State {
  const devices = state.devices.map((d) => (d.uid === deviceUID ? { ...d, isHidden: hidden } : d));
  const others = (state.hiddenDevices ?? []).filter((h) => h.deviceUID !== deviceUID);
  const existing = state.hiddenDevices?.find((h) => h.deviceUID === deviceUID);
  const isConnected = state.devices.some((d) => d.uid === deviceUID);
  const hiddenDevices = hidden
    ? existing
      ? state.hiddenDevices! // already hidden: keeps its place
      : [...others, { deviceUID, deviceName, isConnected }]
    : others;
  return { ...state, devices, hiddenDevices };
}

/** Whether the device has a name of its own in Arlowe Audio Router (false for a helper too old to say). */
export function isRenamed(device: Device): boolean {
  return device.systemName !== undefined && device.name !== device.systemName;
}

/**
 * The state with a connected device renamed, or back to macOS's name with `undefined`, as the helper will show it:
 * trimmed, blank = macOS's name. Where the state names the device by its UID: `devices`, the active device and the
 * hidden devices. (Rules' device names follow from the helper's answer.)
 */
export function withDeviceName(state: State, deviceUID: string, name: string | undefined): State {
  const device = state.devices.find((d) => d.uid === deviceUID);
  if (!device) return state;
  const shown = name?.trim() || device.systemName || device.name;
  const active = state.activeAudioDevice;
  return {
    ...state,
    devices: state.devices.map((d) => (d.uid === deviceUID ? { ...d, name: shown } : d)),
    activeAudioDevice: active?.deviceUID === deviceUID ? { ...active, deviceName: shown } : active,
    hiddenDevices: state.hiddenDevices?.map((h) => (h.deviceUID === deviceUID ? { ...h, deviceName: shown } : h)),
  };
}

/**
 * What to send so the helper's settings match the extension's preferences: only the ones that differ, or undefined if
 * none do. A helper without settings (older than them) gets nothing: it wouldn't understand the request. Nor does a
 * helper without the position get it: it would ignore it, and every run would send it again.
 */
export function settingsToSync(
  current: Settings | undefined,
  preferred: { showVolumeHUD: boolean; volumeHUDPosition: VolumeHUDPosition },
): PutSettingsBody | undefined {
  if (!current) return undefined;
  const body: PutSettingsBody = {};
  if (current.showVolumeHUD !== preferred.showVolumeHUD) body.showVolumeHUD = preferred.showVolumeHUD;
  if (current.volumeHUDPosition !== undefined && current.volumeHUDPosition !== preferred.volumeHUDPosition) {
    body.volumeHUDPosition = preferred.volumeHUDPosition;
  }
  return Object.keys(body).length > 0 ? body : undefined;
}

/** The default output first, the others in their order (the helper sends them by name). Doesn't change `devices`. */
export function defaultFirst(devices: Device[]): Device[] {
  return [...devices.filter((d) => d.isDefault), ...devices.filter((d) => !d.isDefault)];
}

/**
 * A text slider for a list row, which can't show a real one: 0.6 → "━━━━━━●────", like the macOS volume slider.
 * The knob sits on the nearest segment, so the string is always `segments + 1` characters and rows line up.
 */
export function volumeBar(volume: number, segments = 10): string {
  const filled = Math.min(segments, Math.max(0, Math.round(volume * segments)));
  return "━".repeat(filled) + "●" + "─".repeat(segments - filled);
}

/**
 * What a volume pick means for something at `current`: nothing to do ("already at 40%"), or what will change, to show
 * it at once and say so. Picking a volume while muted also unmutes, like the macOS volume keys. The app does that
 * itself (for a device or the system volume when sent `unmute`), so `changes` isn't what to send.
 */
export function volumeChange(
  name: string,
  current: { volume: number; muted: boolean },
  volume: number,
): { already: string } | { changes: { volume: number; muted?: boolean }; message: string } {
  if (!current.muted && Math.abs(current.volume - volume) < 0.005) {
    return { already: `${name} is already at ${formatVolume(volume)}` };
  }
  return current.muted
    ? { changes: { volume, muted: false }, message: `${name}: ${formatVolume(volume)}, unmuted` }
    : { changes: { volume }, message: `${name}: ${formatVolume(volume)}` };
}

/** "40%". */
export function formatVolume(volume: number): string {
  return `${Math.round(volume * 100)}%`;
}

/** What the Output Levels widget shows for one device; the widget adds the icon and color. */
export interface DeviceGauge {
  /** How full the ring is: the device's level, kept while muted (it's what unmuting goes back to). */
  fraction?: number;
  /** The reading beside the ring: "40%", "Muted", or "–" without a volume control. */
  value: string;
  /** After the reading: "Default" and/or "Volume keys", the roles the device has. */
  subtitle?: string;
  /** Shown on hover. */
  tooltip: string;
  muted: boolean;
}

/** The gauge for `device`; `activeDeviceUID` is the Active Audio Device, if one is set. */
export function deviceGauge(device: Device, activeDeviceUID?: string): DeviceGauge {
  const roles = [device.isDefault && "Default", device.uid === activeDeviceUID && "Volume keys"].filter(Boolean);
  const subtitle = roles.length ? roles.join(" · ") : undefined;
  if (device.volume === undefined) {
    return {
      value: "–",
      subtitle,
      tooltip: `${device.name}: no volume control, its level is set on the device itself`,
      muted: device.muted === true,
    };
  }
  const muted = device.muted === true;
  return {
    fraction: device.volume,
    value: muted ? "Muted" : formatVolume(device.volume),
    subtitle,
    tooltip: muted ? `${device.name}: muted, unmutes at ${formatVolume(device.volume)}` : device.name,
    muted,
  };
}
