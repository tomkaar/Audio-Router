// A pretend Arlowe Audio Router for the API reference's playground (routes/api/mock/$.ts),
// and the source of the reference's example responses (lib/openapi.ts).
//
// The real app listens only on a Unix socket on the user's Mac, which a browser can't
// reach. This answers like the app would, from a fixed sample Mac (`sampleState`), and
// remembers nothing: every request starts from the same state. A PUT answers with what the
// app would answer after the change, but the next GET /v1/state shows the sample again.
//
// The behaviour follows openapi.yaml and Arlowe/Server/APIRoutes.swift, including the
// error codes and messages. The HTTP route enforces its request-body limit.

type Json = Record<string, unknown>

interface Device {
  uid: string
  name: string
  systemName: string
  transport: string
  isDefault: boolean
  volume?: number
  muted?: boolean
  isHidden: boolean
}

interface Destination {
  deviceUID?: string
  followsSystemDefault: boolean
  deviceName?: string
  volume: number
  muted: boolean
  status: string
  error?: string
}

interface Rule extends Omit<Destination, "status"> {
  bundleId: string
  appName?: string
  status: string
  destinations: Array<Destination>
}

const EARPODS = "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1"
const EARPODS_MIC = "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:2"
const SPEAKERS = "BuiltInSpeakerDevice"
const MONITOR = "1E6DD35B-0000-0000-0220-0104B5462778_0C80D020"
const MIC = "BuiltInMicrophoneDevice"

const devices: Array<Device> = [
  { uid: EARPODS, name: "Desk EarPods", systemName: "EarPods", transport: "usb", isDefault: false, volume: 0.5, muted: false, isHidden: false },
  { uid: MONITOR, name: "LG ULTRAGEAR", systemName: "LG ULTRAGEAR", transport: "displayport", isDefault: false, isHidden: true },
  { uid: SPEAKERS, name: "MacBook Pro Speakers", systemName: "MacBook Pro Speakers", transport: "built-in", isDefault: true, volume: 0.6, muted: false, isHidden: false },
]

const inputDevices: Array<Device> = [
  { uid: EARPODS_MIC, name: "Desk EarPods", systemName: "EarPods Microphone", transport: "usb", isDefault: false, volume: 0.49, muted: false, isHidden: false },
  { uid: MIC, name: "MacBook Pro Microphone", systemName: "MacBook Pro Microphone", transport: "built-in", isDefault: true, volume: 0.75, muted: false, isHidden: false },
]

const apps = [
  { bundleId: "com.apple.Music", name: "Music", isPlaying: true },
  { bundleId: "com.apple.Safari", name: "Safari", isPlaying: false },
  { bundleId: "com.spotify.client", name: "Spotify", isPlaying: false },
]

const rules: Array<Rule> = [
  {
    bundleId: "com.apple.Music",
    appName: "Music",
    deviceUID: EARPODS,
    followsSystemDefault: false,
    deviceName: "Desk EarPods",
    volume: 1,
    muted: false,
    status: "active",
    destinations: [
      { deviceUID: EARPODS, followsSystemDefault: false, deviceName: "Desk EarPods", volume: 1, muted: false, status: "active" },
      { deviceUID: "58-18-62-38-AE-26:output", followsSystemDefault: false, deviceName: "WH-1000XM6", volume: 0.5, muted: false, status: "device-missing" },
    ],
  },
  {
    bundleId: "com.apple.Safari",
    appName: "Safari",
    followsSystemDefault: true,
    deviceName: "MacBook Pro Speakers",
    volume: 0.4,
    muted: true,
    status: "active",
    destinations: [
      { followsSystemDefault: true, deviceName: "MacBook Pro Speakers", volume: 0.4, muted: true, status: "active" },
    ],
  },
]

export const sampleState = {
  version: "0.5.0",
  permission: "granted",
  devices,
  apps,
  rules,
  systemVolume: { deviceUID: SPEAKERS, deviceName: "MacBook Pro Speakers", volume: 0.6, muted: false },
  activeAudioDevice: { deviceUID: EARPODS, deviceName: "Desk EarPods", isConnected: true, volume: 0.5, muted: false, volumeKeys: "active" },
  hiddenDevices: [{ deviceUID: MONITOR, deviceName: "LG ULTRAGEAR", isConnected: true }],
  settings: {
    showVolumeHUD: true,
    volumeHUDPosition: "topRight",
    mcp: { enabled: false, observe: false, adjust: false, route: false },
  },
  inputDevices,
  hiddenInputs: [] as Array<unknown>,
}

export interface MockResponse {
  status: number
  headers: Record<string, string>
  body?: string
}

// The app writes JSON with sorted keys; so does the mock, so answers look the same.
function sortedJson(value: unknown, indent?: number): string {
  return JSON.stringify(
    value,
    (_key, v: unknown) =>
      v && typeof v === "object" && !Array.isArray(v)
        ? Object.fromEntries(Object.entries(v as Json).sort(([a], [b]) => a.localeCompare(b)))
        : v,
    indent,
  )
}

const JSON_TYPE = { "Content-Type": "application/json; charset=utf-8" }

function ok(value: unknown, status = 200): MockResponse {
  return { status, headers: JSON_TYPE, body: sortedJson(value, 2) }
}

function empty(status: 202 | 204): MockResponse {
  return { status, headers: {} }
}

function fail(status: number, code: string, message: string, headers: Record<string, string> = {}): MockResponse {
  return { status, headers: { ...JSON_TYPE, ...headers }, body: sortedJson({ error: { code, message } }, 2) }
}

function methodNotAllowed(allow: Array<string>): MockResponse {
  return fail(405, "method_not_allowed", `Allowed: ${allow.join(", ")}`, { Allow: allow.join(", ") })
}

function sse(events: Array<[string, unknown]>): MockResponse {
  return {
    status: 200,
    headers: { "Content-Type": "text/event-stream; charset=utf-8", "Cache-Control": "no-cache" },
    body: events.map(([event, data]) => `event: ${event}\ndata: ${sortedJson(data)}\n\n`).join(""),
  }
}

// Parses a JSON object body. Fields of the wrong type are refused, as Swift's Codable does.
function parseBody(body: string | undefined, example: string, fields: Record<string, "string" | "number" | "boolean">): Json | MockResponse {
  const refused = fail(400, "invalid_body", `Expected a JSON body like ${example}`)
  let value: unknown
  try {
    value = JSON.parse(body?.trim() ? body : "{}")
  } catch {
    return refused
  }
  if (!value || typeof value !== "object" || Array.isArray(value)) return refused
  for (const [key, type] of Object.entries(fields)) {
    const field = (value as Json)[key]
    if (field !== undefined && field !== null && typeof field !== type) return refused
  }
  return value as Json
}

// A refusal rather than a value. Devices and rules have no `headers`, so this can't mistake them.
const isResponse = (value: object): value is MockResponse =>
  "headers" in value && typeof (value as MockResponse).status === "number"

function checkVolume(volume: unknown): MockResponse | undefined {
  if (typeof volume === "number" && (volume < 0 || volume > 1 || !Number.isFinite(volume)))
    return fail(400, "invalid_volume", `volume must be between 0 and 1, got ${volume}`)
  return undefined
}

const VOLUME_EXAMPLE = '{"volume": 0.5, "muted": false}'
const VOLUME_FIELDS = { volume: "number", muted: "boolean" } as const
const OUTPUT_VOLUME_FIELDS = { ...VOLUME_FIELDS, unmute: "boolean" } as const

const output = (uid: string) => devices.find((d) => d.uid === uid)
const input = (uid: string) => inputDevices.find((d) => d.uid === uid)
const defaultOutput = () => devices.find((d) => d.isDefault)!

// A device's volume and mute after a PUT of {volume, muted}: both optional and independent. `unmute` (outputs only)
// unmutes a muted device.
function withLevel<T extends { volume?: number; muted?: boolean }>(target: T, name: string, put: Json): T | MockResponse {
  if ((put.volume !== undefined && target.volume === undefined) || (put.muted !== undefined && target.muted === undefined))
    return fail(400, "volume_unsupported", `${name} has no ${put.volume !== undefined ? "volume control" : "mute"} Arlowe Audio Router can set`)
  return {
    ...target,
    ...(put.unmute === true && target.muted && { muted: false }),
    ...(typeof put.volume === "number" && { volume: put.volume }),
    ...(typeof put.muted === "boolean" && { muted: put.muted }),
  }
}

function destinationFor(where: { deviceUID?: string; followsSystemDefault: boolean }, level: { volume: number; muted: boolean }, isRunning: boolean): Destination {
  const device = where.followsSystemDefault ? defaultOutput() : output(where.deviceUID!)
  const status = !device ? "device-missing" : isRunning ? "active" : "waiting-for-app"
  return {
    ...(where.deviceUID && { deviceUID: where.deviceUID }),
    followsSystemDefault: where.followsSystemDefault,
    ...(device && { deviceName: device.name }),
    volume: level.volume,
    muted: level.muted,
    status,
  }
}

// The rule's flat fields describe its main destination, the first one.
function ruleFrom(bundleId: string, appName: string | undefined, destinations: Array<Destination>): Rule {
  const main = destinations[0]
  const playing = destinations.some((d) => d.status === "active" || d.status === "waiting-for-app")
  return {
    bundleId,
    ...(appName && { appName }),
    ...(main.deviceUID && { deviceUID: main.deviceUID }),
    followsSystemDefault: main.followsSystemDefault,
    ...(main.deviceName && { deviceName: main.deviceName }),
    volume: main.volume,
    muted: main.muted,
    status: playing ? (destinations.find((d) => d.status === "active") ? "active" : "waiting-for-app") : "device-missing",
    destinations,
  }
}

const BUNDLE_ID = /^[A-Za-z0-9._-]+$/

function putRule(bundleId: string, body: string | undefined): MockResponse {
  const put = parseBody(body, '{"deviceUID": "…"}', { deviceUID: "string", followsSystemDefault: "boolean", appName: "string", volume: "number", muted: "boolean" })
  if (isResponse(put)) return put
  if (put.deviceUID === "") return fail(400, "invalid_body", "deviceUID must not be empty")
  if (put.deviceUID !== undefined && put.followsSystemDefault === true)
    return fail(400, "invalid_body", "Give deviceUID or followsSystemDefault, not both")
  const badVolume = checkVolume(put.volume)
  if (badVolume) return badVolume
  if (typeof put.deviceUID === "string" && !output(put.deviceUID))
    return fail(400, "device_not_found", `No connected output device with UID ${put.deviceUID}`)

  const existing = rules.find((r) => r.bundleId.toLowerCase() === bundleId.toLowerCase())
  const app = apps.find((a) => a.bundleId.toLowerCase() === bundleId.toLowerCase())
  if (!existing && put.deviceUID === undefined && put.followsSystemDefault !== true)
    return fail(400, "invalid_body", "A new rule needs deviceUID or followsSystemDefault: true")

  const where =
    typeof put.deviceUID === "string"
      ? { deviceUID: put.deviceUID, followsSystemDefault: false }
      : put.followsSystemDefault === true
        ? { followsSystemDefault: true }
        : { deviceUID: existing!.deviceUID, followsSystemDefault: existing!.followsSystemDefault }
  const level = {
    volume: typeof put.volume === "number" ? put.volume : (existing?.volume ?? 1),
    muted: typeof put.muted === "boolean" ? put.muted : (existing?.muted ?? false),
  }
  const main = destinationFor(where, level, !!app)
  // The other destinations stay; one on the new main device merges into it.
  const others = (existing?.destinations.slice(1) ?? []).filter((d) =>
    where.followsSystemDefault ? !d.followsSystemDefault : d.deviceUID !== where.deviceUID,
  )
  const appName = typeof put.appName === "string" ? put.appName : (existing?.appName ?? app?.name)
  return ok(ruleFrom(existing?.bundleId ?? bundleId, appName, [main, ...others]))
}

/** The `appName` of a request body, if it has one. */
function givenName(put: Json): string | undefined {
  return typeof put.appName === "string" ? put.appName : undefined
}

function putAppOutput(bundleId: string, body: string | undefined): MockResponse {
  const put = parseBody(body, '{"device": "…"}', { device: "string", add: "boolean", appName: "string" })
  if (isResponse(put)) return put
  const { device } = put
  if (typeof device !== "string") return fail(400, "invalid_body", 'Expected a JSON body like {"device": "…"}')
  if (device === "") return fail(400, "invalid_device", 'Give a device UID, or "default"')
  const isDefault = device === "default"
  if (!isDefault && !output(device)) return fail(400, "device_not_found", `No connected output device with UID ${device}`)

  const rule = rules.find((r) => r.bundleId.toLowerCase() === bundleId.toLowerCase())
  const app = apps.find((a) => a.bundleId.toLowerCase() === bundleId.toLowerCase())
  const existing = rule?.destinations.find((d) => (isDefault ? d.followsSystemDefault : d.deviceUID === device))
  const adding = put.add === true
  const from = adding ? undefined : rule
  const where = isDefault ? { followsSystemDefault: true } : { deviceUID: device, followsSystemDefault: false }
  const target = existing ?? destinationFor(where, { volume: from?.volume ?? 1, muted: from?.muted ?? false }, !!app)
  const others = adding ? (rule?.destinations ?? []) : []
  const destinations = existing && adding ? others : [...others, target]
  return ok(ruleFrom(rule?.bundleId ?? bundleId, rule?.appName ?? givenName(put) ?? app?.name, destinations))
}

function putAppVolume(bundleId: string, body: string | undefined): MockResponse {
  const put = parseBody(body, '{"volume": 0.5}', { volume: "number", device: "string", allDevices: "boolean", createRule: "boolean", appName: "string" })
  if (isResponse(put)) return put
  if (typeof put.volume !== "number") return fail(400, "invalid_body", 'Expected a JSON body like {"volume": 0.5}')
  const badVolume = checkVolume(put.volume)
  if (badVolume) return badVolume
  const { volume, device } = put
  if (device !== undefined && put.allDevices === true) return fail(400, "invalid_body", "Give device or allDevices, not both")
  if (device === "") return fail(400, "invalid_device", 'Give a device UID, or "default"')

  const rule = rules.find((r) => r.bundleId.toLowerCase() === bundleId.toLowerCase())
  if (!rule) {
    if (put.createRule !== true || device !== undefined)
      return fail(404, "rule_not_found", `No rule for ${bundleId}: route it first with PUT /v1/rules/${bundleId}`)
    const app = apps.find((a) => a.bundleId.toLowerCase() === bundleId.toLowerCase())
    return ok(ruleFrom(bundleId, givenName(put) ?? app?.name, [destinationFor({ followsSystemDefault: true }, { volume, muted: false }, !!app)]))
  }
  const isTarget = (d: Destination) => device === undefined || (device === "default" ? d.followsSystemDefault : d.deviceUID === device)
  if (!rule.destinations.some(isTarget))
    return fail(404, "destination_not_found", `${bundleId} doesn't play on ${device === "default" ? "system default" : device}`)
  if (device === undefined && put.allDevices !== true && rule.destinations.length > 1)
    return fail(409, "several_devices", `${bundleId} plays on ${rule.destinations.length} devices: give device, or allDevices: true`)
  return ok(ruleFrom(rule.bundleId, rule.appName, rule.destinations.map((d) => (isTarget(d) ? { ...d, volume, muted: false } : d))))
}

function putAppMute(bundleId: string, body: string | undefined): MockResponse {
  const put = parseBody(body, '{"muted": true}', { muted: "boolean", createRule: "boolean", appName: "string" })
  if (isResponse(put)) return put
  if (typeof put.muted !== "boolean") return fail(400, "invalid_body", 'Expected a JSON body like {"muted": true}')
  const muted = put.muted
  const rule = rules.find((r) => r.bundleId.toLowerCase() === bundleId.toLowerCase())
  if (rule) return ok(ruleFrom(rule.bundleId, rule.appName, rule.destinations.map((d) => ({ ...d, muted }))))
  if (put.createRule !== true)
    return fail(404, "rule_not_found", `No rule for ${bundleId}: route it first with PUT /v1/rules/${bundleId}`)
  const app = apps.find((a) => a.bundleId.toLowerCase() === bundleId.toLowerCase())
  return ok(ruleFrom(bundleId, givenName(put) ?? app?.name, [destinationFor({ followsSystemDefault: true }, { volume: 1, muted }, !!app)]))
}

function putDestination(bundleId: string, device: string, body: string | undefined): MockResponse {
  const put = parseBody(body, VOLUME_EXAMPLE, VOLUME_FIELDS)
  if (isResponse(put)) return put
  const badVolume = checkVolume(put.volume)
  if (badVolume) return badVolume
  const rule = rules.find((r) => r.bundleId.toLowerCase() === bundleId.toLowerCase())
  if (!rule) return fail(404, "rule_not_found", `No rule for ${bundleId}: route it first with PUT /v1/rules/${bundleId}`)

  const isDefault = device === "default"
  const index = rule.destinations.findIndex((d) => (isDefault ? d.followsSystemDefault : d.deviceUID === device))
  const destinations = [...rule.destinations]
  if (index >= 0) {
    // An existing destination: only the fields given change, no device check.
    const current = destinations[index]
    destinations[index] = {
      ...current,
      ...(typeof put.volume === "number" && { volume: put.volume }),
      ...(typeof put.muted === "boolean" && { muted: put.muted }),
    }
  } else {
    if (!isDefault && !output(device)) return fail(400, "device_not_found", `No connected output device with UID ${device}`)
    const level = { volume: typeof put.volume === "number" ? put.volume : 1, muted: put.muted === true }
    const where = isDefault ? { followsSystemDefault: true } : { deviceUID: device, followsSystemDefault: false }
    destinations.push(destinationFor(where, level, rule.status === "active"))
  }
  return ok(ruleFrom(rule.bundleId, rule.appName, destinations))
}

function putDeviceUID(body: string | undefined): string | MockResponse {
  const put = parseBody(body, '{"deviceUID": "…"}', { deviceUID: "string" })
  if (isResponse(put)) return put
  if (typeof put.deviceUID !== "string") return fail(400, "invalid_body", 'Expected a JSON body like {"deviceUID": "…"}')
  return put.deviceUID
}

function hidden(uid: string, list: Array<Device>, otherList: Array<Device>) {
  const device = list.find((d) => d.uid === uid) ?? otherList.find((d) => d.uid === uid)
  return { deviceUID: uid, ...(device && { deviceName: device.name }), isConnected: !!list.find((d) => d.uid === uid) }
}

/**
 * Answers one request as the app would. `path` is the API path (`/v1/state`), with each
 * segment still percent-encoded.
 */
export function handleMockRequest(method: string, path: string, body?: string): MockResponse {
  let segments: Array<string>
  try {
    segments = path.split("/").filter(Boolean).map(decodeURIComponent)
  } catch {
    return fail(400, "bad_request", "Malformed percent-encoding in the path")
  }
  const route = segments.join("/")
  const notFound = fail(404, "not_found", `No route for ${method} ${path}`)
  if (segments[0] !== "v1") return notFound
  const [, resource, id, sub, extra] = segments

  switch (true) {
    case route === "v1/state":
      return method === "GET" ? ok(sampleState) : methodNotAllowed(["GET"])

    case route === "v1/events":
      return method === "GET" ? sse([["state", sampleState]]) : methodNotAllowed(["GET"])

    case route === "v1/system-volume": {
      if (method !== "PUT") return methodNotAllowed(["PUT"])
      const put = parseBody(body, VOLUME_EXAMPLE, OUTPUT_VOLUME_FIELDS)
      if (isResponse(put)) return put
      const bad = checkVolume(put.volume)
      if (bad) return bad
      const result = withLevel(sampleState.systemVolume, sampleState.systemVolume.deviceName, put)
      return isResponse(result) ? result : ok(result)
    }

    case resource === "devices" && segments.length === 4 && sub === "volume": {
      if (method !== "PUT") return methodNotAllowed(["PUT"])
      const put = parseBody(body, VOLUME_EXAMPLE, OUTPUT_VOLUME_FIELDS)
      if (isResponse(put)) return put
      const bad = checkVolume(put.volume)
      if (bad) return bad
      const device = output(id)
      if (!device) return fail(404, "device_not_found", `No connected output device with UID ${id}`)
      const result = withLevel(device, device.name, put)
      return isResponse(result) ? result : ok(result)
    }

    case resource === "devices" && segments.length === 4 && sub === "name": {
      if (method === "DELETE") return empty(204)
      if (method !== "PUT") return methodNotAllowed(["PUT", "DELETE"])
      const put = parseBody(body, '{"name": "Desk Speakers"}', { name: "string" })
      if (isResponse(put)) return put
      if (typeof put.name !== "string") return fail(400, "invalid_body", 'Expected a JSON body like {"name": "Desk Speakers"}')
      const name = put.name.trim()
      if (name.length > 100) return fail(400, "invalid_name", "A device name can be at most 100 characters")
      const device = output(id) ?? input(id)
      if (!device) return fail(404, "device_not_found", `No connected audio device with UID ${id}`)
      return ok({ ...device, name: name || device.systemName })
    }

    case route === "v1/default-output": {
      if (method !== "PUT") return methodNotAllowed(["PUT"])
      const uid = putDeviceUID(body)
      if (typeof uid !== "string") return uid
      const device = output(uid)
      if (!device) return fail(400, "device_not_found", `No connected output device with UID ${uid}`)
      return ok({ ...device, isDefault: true })
    }

    case route === "v1/active-device": {
      if (method === "DELETE") return empty(204)
      if (method !== "PUT") return methodNotAllowed(["PUT", "DELETE"])
      const uid = putDeviceUID(body)
      if (typeof uid !== "string") return uid
      const device = output(uid)
      if (!device) return fail(400, "device_not_found", `No connected output device with UID ${uid}`)
      return ok({
        deviceUID: device.uid,
        deviceName: device.name,
        isConnected: true,
        ...(device.volume !== undefined && { volume: device.volume }),
        ...(device.muted !== undefined && { muted: device.muted }),
        volumeKeys: "active",
      })
    }

    case resource === "hidden-devices" && segments.length === 3:
      if (method === "PUT") return ok(hidden(id, devices, inputDevices))
      if (method === "DELETE") return empty(204)
      return methodNotAllowed(["PUT", "DELETE"])

    case route === "v1/default-input": {
      if (method !== "PUT") return methodNotAllowed(["PUT"])
      const uid = putDeviceUID(body)
      if (typeof uid !== "string") return uid
      const device = input(uid)
      if (!device) return fail(400, "device_not_found", `No connected input device with UID ${uid}`)
      return ok({ ...device, isDefault: true })
    }

    case resource === "input-devices" && segments.length === 4 && sub === "volume": {
      if (method !== "PUT") return methodNotAllowed(["PUT"])
      const put = parseBody(body, VOLUME_EXAMPLE, VOLUME_FIELDS)
      if (isResponse(put)) return put
      const bad = checkVolume(put.volume)
      if (bad) return bad
      const device = input(id)
      if (!device) return fail(404, "device_not_found", `No connected input device with UID ${id}`)
      const result = withLevel(device, device.name, put)
      return isResponse(result) ? result : ok(result)
    }

    case resource === "hidden-inputs" && segments.length === 3:
      if (method === "PUT") return ok(hidden(id, inputDevices, devices))
      if (method === "DELETE") return empty(204)
      return methodNotAllowed(["PUT", "DELETE"])

    case route === "v1/settings": {
      if (method !== "PUT") return methodNotAllowed(["PUT"])
      const put = parseBody(body, '{"showVolumeHUD": true}', { showVolumeHUD: "boolean", volumeHUDPosition: "string" })
      if (isResponse(put)) return put
      if (put.volumeHUDPosition !== undefined && !["topLeft", "topMiddle", "topRight"].includes(put.volumeHUDPosition as string))
        return fail(400, "invalid_body", 'Expected a JSON body like {"volumeHUDPosition": "topRight"}')
      const mcpPatch = (put as { mcp?: unknown }).mcp
      let mcp = sampleState.settings.mcp
      if (mcpPatch !== undefined) {
        if (!mcpPatch || typeof mcpPatch !== "object" || Array.isArray(mcpPatch))
          return fail(400, "invalid_body", 'Expected `mcp` to be an object like {"enabled": true, "observe": true}')
        for (const [key, value] of Object.entries(mcpPatch))
          if (!["enabled", "observe", "adjust", "route"].includes(key) || (value !== undefined && typeof value !== "boolean"))
            return fail(400, "invalid_body", 'Expected `mcp` to be an object like {"enabled": true, "observe": true}')
        mcp = { ...mcp, ...(mcpPatch as Partial<typeof mcp>) }
      }
      const { mcp: _ignored, ...flat } = put as typeof put & { mcp?: unknown }
      return ok({ ...sampleState.settings, ...flat, mcp })
    }

    case resource === "rules" && (segments.length === 3 || (segments.length === 4 && ["output", "volume", "mute"].includes(sub)) || (segments.length === 5 && sub === "destinations")): {
      if (!BUNDLE_ID.test(id)) return fail(400, "invalid_bundle_id", `"${id}" is not a bundle ID (letters, digits, '.', '-', '_')`)
      if (segments.length === 3) {
        if (method === "PUT") return putRule(id, body)
        if (method === "DELETE") return empty(204)
        return methodNotAllowed(["PUT", "DELETE"])
      }
      if (sub === "output") return method === "PUT" ? putAppOutput(id, body) : methodNotAllowed(["PUT"])
      if (sub === "volume") return method === "PUT" ? putAppVolume(id, body) : methodNotAllowed(["PUT"])
      if (sub === "mute") return method === "PUT" ? putAppMute(id, body) : methodNotAllowed(["PUT"])
      if (!extra) return fail(400, "invalid_device", 'Give a device UID, or "default"')
      if (method === "PUT") return putDestination(id, extra, body)
      if (method === "DELETE") return empty(204)
      return methodNotAllowed(["PUT", "DELETE"])
    }

    default:
      return notFound
  }
}
