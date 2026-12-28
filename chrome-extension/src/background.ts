// The extension's service worker: one per browser profile.
//
// It keeps every frame's last session (sent by content.ts), and sends Arlowe Audio Router **one session per tab** through
// Arlowe Audio Router's native messaging host (NativeHost.swift in the app): the whole list, about half a second after the
// last change (YouTube drops and re-adds next/previous on a track change; YouTube Music sends a track's title and its
// album a moment apart: one message instead of several). Arlowe Audio Router's commands come back the same way and go to the
// tab's frame.
//
// While the host connection is open, Chrome keeps this service worker running. When the connection drops (Arlowe Audio Router
// isn't installed, the host crashed) it reconnects after 1 s, then 2, 4… up to a minute. If Chrome stops the worker
// meanwhile, the next message from a page starts it again, and it connects at once.
//
// Console (chrome://extensions ▸ Arlowe Audio Router ▸ "service worker"):
//
//   status()                        the host connection, Arlowe Audio Router, and the list last sent
//   debug(true)                     log every session and message (off by default)
//   playing()                       table of tabs that play or have a session, per frame
//   send(tabId, "playPause")        also "previous", "next"; a third argument picks "element" or "handler"
//   seek(tabId, 60)                 seconds; a third argument picks "element" or "handler"
//   stats()                         session messages per tab and per minute; resetStats() starts over
//   reconnect()                     drop the host connection and connect again

import { artworkSources, MAX_ARTWORK_DATA_LENGTH } from "./artwork.ts";
import {
  HOST_NAME,
  type ArtworkRequest,
  type Command,
  type CommandMessage,
  type CommandResult,
  type FromHost,
  type ResendMessage,
  type SessionMessage,
  type ToHost,
  type Via,
} from "./messages.ts";
import { predictedPosition, type TabSession } from "./session.ts";
import {
  debounceDecision,
  fitBodyLimit,
  pickFrame,
  reconnectDelay,
  wireSessions,
  type TabEntry,
  type WireSession,
} from "./tabs.ts";

/** How long the sessions must stay unchanged before they're sent. */
const SETTLE_MS = 500;
/** Upper bound on how long the settle timer can delay a send, measured from the first pending change in the
 * current batch. One tab that spams metadata faster than SETTLE_MS would otherwise keep resetting the shared
 * debounce timer and starve every other tab's updates (CWE-400); after MAX_SETTLE_MS we flush whatever's
 * there, so every tab's changes reach the app within bounded time. */
const MAX_SETTLE_MS = 2000;

let debugLogging = false;
const tabs = new Map<number, TabEntry>();
const counts = new Map<number, { messages: number; since: number }>();

// --- Sessions from the content scripts ---

chrome.runtime.onMessage.addListener((message: SessionMessage, sender) => {
  if (message?.type !== "session") return false;
  const tabId = sender.tab?.id;
  if (tabId === undefined) return false;
  const frameId = sender.frameId ?? 0;

  let tab = tabs.get(tabId);
  if (!tab) tabs.set(tabId, (tab = { frames: new Map() }));
  const previous = tab.frames.get(frameId)?.session ?? null;
  tab.frames.set(frameId, { session: message.session, receivedAt: Date.now() });
  if (sender.tab?.url) tab.url = sender.tab.url;

  const count = counts.get(tabId) ?? { messages: 0, since: Date.now() };
  count.messages += 1;
  counts.set(tabId, count);

  if (debugLogging) {
    const where = `tab ${tabId} frame ${frameId}`;
    if (message.session) {
      const changed = previous ? ` {changed: ${changes(previous, message.session).join(" ") || "position only"}}` : "";
      console.log(`[session] ${where}: ${describe(message.session)}${changed}`, message.session);
    } else console.log(`[session] ${where}: ended`);
  }
  scheduleSend();
  return false;
});

chrome.tabs.onRemoved.addListener((tabId) => {
  counts.delete(tabId);
  if (tabs.delete(tabId)) scheduleSend();
});

// This worker may be new (Chrome started it, or restarted it after stopping it): ask every page for its session
// again, since what the last worker had is gone. Pages without a content script (chrome://…) just don't answer.
void chrome.tabs.query({}).then((all) => {
  const resend: ResendMessage = { type: "resend" };
  for (const tab of all) {
    if (tab.id !== undefined) chrome.tabs.sendMessage(tab.id, resend).catch(() => {});
  }
});

// --- Sending to Arlowe Audio Router ---

let settleTimer: ReturnType<typeof setTimeout> | undefined;
/** When the first still-pending change arrived; cleared on every send so the max-wait clock restarts. */
let firstPendingAt: number | undefined;
/** The list last given to the host, as JSON: an unchanged list isn't sent again. null: send whatever there is. */
let lastSent: string | null = null;
let lastSentList: WireSession[] = [];

function scheduleSend() {
  const now = Date.now();
  if (firstPendingAt === undefined) firstPendingAt = now;
  clearTimeout(settleTimer);
  settleTimer = undefined;
  const decision = debounceDecision(now, firstPendingAt, SETTLE_MS, MAX_SETTLE_MS);
  if (decision.action === "flush") {
    sendSessions();
  } else {
    settleTimer = setTimeout(sendSessions, decision.delay);
  }
}

function sendSessions() {
  settleTimer = undefined;
  firstPendingAt = undefined;
  if (!port) return; // sent once connected
  const all = wireSessions(tabs);
  // Drop the biggest entries until the `{"sessions":…}` body fits Arlowe Audio Router's HTTP cap. One
  // oversized tab must not block every other tab's update.
  const sessions = fitBodyLimit(all);
  const json = JSON.stringify(sessions);
  if (json === lastSent) return;
  post({ type: "sessions", sessions });
  lastSent = json;
  lastSentList = sessions;
  if (debugLogging) {
    const dropped = all.length - sessions.length;
    const note = dropped > 0 ? ` (dropped ${dropped} oversized)` : "";
    console.log(`[host] sent ${sessions.length} session(s)${note}`, sessions);
  }
}

// --- The host ---

let port: chrome.runtime.Port | undefined;
let failedAttempts = 0;
let reconnectTimer: ReturnType<typeof setTimeout> | undefined;
/** Whether the host reaches the running Arlowe Audio Router (its last status message). */
let arloweAudioRouterConnected = false;
let hostInfo = "";

function connect() {
  clearTimeout(reconnectTimer);
  const connection = chrome.runtime.connectNative(HOST_NAME);
  port = connection;
  arloweAudioRouterConnected = false;
  connection.onMessage.addListener((message: FromHost) => handleHost(message));
  connection.onDisconnect.addListener(() => {
    // lastError says why: "Specified native messaging host not found." (no host manifest: Arlowe Audio Router never ran, or
    // this extension's ID isn't in its allowed_origins), "Native host has exited." (the host quit or crashed), …
    const reason = chrome.runtime.lastError?.message ?? "no reason given";
    if (port !== connection) return; // replaced by reconnect()
    port = undefined;
    arloweAudioRouterConnected = false;
    const delay = reconnectDelay(failedAttempts++);
    console.warn(`[host] disconnected (${reason}); connecting again in ${delay / 1000} s`);
    reconnectTimer = setTimeout(connect, delay);
  });
  post({ type: "hello" });
  // A new host knows nothing yet: give it the list now, not after the next change.
  lastSent = null;
  sendSessions();
}

function post(message: ToHost) {
  port?.postMessage(message);
}

function handleHost(message: FromHost) {
  switch (message.type) {
    case "hello": {
      failedAttempts = 0;
      const browser = message.browser.name ? `${message.browser.name} (${message.browser.bundleID})` : "unknown";
      hostInfo = `${message.app} ${message.version}, browser: ${browser}`;
      console.log(`[host] connected to ${hostInfo}`);
      break;
    }
    case "status":
      arloweAudioRouterConnected = message.connected;
      console.log(`[host] Arlowe Audio Router ${message.connected ? "is running" : "isn't running (the host keeps trying)"}`);
      break;
    case "artwork-request":
      void requestArtwork(message.tabId, message.requestId);
      break;
    case "command": {
      if (debugLogging) console.log(`[host] command for tab ${message.tabId}: ${message.command}`, message);
      const { tabId, command, position } = message;
      const done = command === "focus" ? focusTab(tabId) : runCommand(tabId, command, "auto", position);
      void done.then((result) => {
        if (!result.ok) console.warn(`[host] command ${command} for tab ${tabId} failed`, result);
      });
      break;
    }
  }
}

connect();

async function requestArtwork(tabId: number, requestId: string) {
  const connection = port;
  const frame = pickFrame(tabs.get(tabId)?.frames ?? new Map());
  const sources = frame ? artworkSources(frame.session.artwork) : [];
  let data: string | null = null;
  if (frame && sources.length > 0) {
    const message: ArtworkRequest = { type: "artwork-request", sources };
    try {
      const answer: unknown = await chrome.tabs.sendMessage(tabId, message, { frameId: frame.frameId });
      if (typeof answer === "string" && answer.length <= MAX_ARTWORK_DATA_LENGTH) data = answer;
    } catch {
      // The selected frame closed or has an older content script.
    }
  }
  if (connection === port) post({ type: "artwork", requestId, data });
}

// --- Commands ---

/** Runs a command in the tab's frame: the one its session in Arlowe Audio Router came from. */
async function runCommand(tabId: number, command: Command, via: Via, position?: number): Promise<CommandResult> {
  const frameId = pickFrame(tabs.get(tabId)?.frames ?? new Map())?.frameId ?? 0;
  const message: CommandMessage = { type: "command", command, via, position };
  try {
    const result = (await chrome.tabs.sendMessage(tabId, message, { frameId })) as CommandResult | undefined;
    if (debugLogging) console.log(`[command] tab ${tabId} frame ${frameId}: ${command}`, result);
    return result ?? { ok: false, error: "no answer" };
  } catch (error) {
    // No content script in that frame: the tab was open before the extension was (re)loaded. Reload the tab.
    const noScript = String(error).includes("Receiving end does not exist");
    const hint = noScript ? " (no content script: reload the tab, it was open before the extension was reloaded)" : "";
    return { ok: false, error: String(error) + hint };
  }
}

/** Brings a tab to the front: selects it in its window and focuses that window (Arlowe Audio Router also activates the
 * browser app). The service worker's job, not the page's: it needs chrome.tabs and chrome.windows. */
async function focusTab(tabId: number): Promise<CommandResult> {
  try {
    const tab = await chrome.tabs.update(tabId, { active: true });
    if (tab?.windowId !== undefined) await chrome.windows.update(tab.windowId, { focused: true });
    return { ok: true };
  } catch (error) {
    return { ok: false, error: String(error) };
  }
}

// --- Console helpers ---

function status() {
  console.log(
    `host: ${port ? `connected (${hostInfo || "waiting for hello"})` : "not connected"}\n` +
      `Arlowe Audio Router: ${arloweAudioRouterConnected ? "running" : "not reachable"}\n` +
      `tabs with a session: ${wireSessions(tabs).length}, last sent: ${lastSentList.length}`,
  );
  if (lastSentList.length > 0) console.table(lastSentList.map(({ artwork: _artwork, ...rest }) => rest));
}

function debug(on = true) {
  debugLogging = on;
  console.log(`[debug] ${on ? "on" : "off"}`);
}

async function playing() {
  const all = await chrome.tabs.query({});
  const now = Date.now();
  const rows: Record<string, unknown>[] = [];
  for (const tab of all) {
    if (tab.id === undefined) continue;
    const entry = tabs.get(tab.id);
    const frames = [...(entry?.frames ?? new Map()).entries()].filter(([, f]) => f.session);
    if (!tab.audible && frames.length === 0) continue;
    if (frames.length === 0) rows.push({ tab: tab.id, audible: tab.audible, tabTitle: tab.title, session: "—" });
    const shown = entry ? pickFrame(entry.frames)?.frameId : undefined;
    for (const [frameId, { session }] of frames) {
      const s = session as TabSession;
      rows.push({
        tab: tab.id,
        frame: frameId,
        shown: frameId === shown,
        audible: tab.audible,
        tabMuted: tab.mutedInfo?.muted,
        state: s.state,
        elementMuted: s.muted,
        title: s.title,
        artist: s.artist,
        position: time(positionNow(s, now)),
        duration: s.isLive ? "live" : time(s.duration),
        prev: s.canPrevious,
        next: s.canNext,
        metadata: s.spike.metadataSource,
        positionFrom: s.spike.positionSource,
        actions: s.spike.actions.join(" "),
      });
    }
  }
  console.table(rows);
}

async function send(tabId: number, command: Command, via: Via = "auto", position?: number) {
  const result = await runCommand(tabId, command, via, position);
  console.log(`[command] tab ${tabId}: ${command}`, result);
  return result;
}

function seek(tabId: number, seconds: number, via: Via = "auto") {
  return send(tabId, "seek", via, seconds);
}

function stats() {
  const now = Date.now();
  console.table(
    [...counts.entries()].map(([tab, { messages, since }]) => {
      const minutes = (now - since) / 60_000;
      return {
        tab,
        messages,
        minutes: minutes.toFixed(1),
        perMinute: (messages / Math.max(minutes, 1 / 60)).toFixed(1),
      };
    }),
  );
}

function resetStats() {
  counts.clear();
  console.log("[stats] reset");
}

function reconnect() {
  const old = port;
  port = undefined; // so its disconnect isn't taken for a failure
  old?.disconnect();
  failedAttempts = 0;
  connect();
}

Object.assign(globalThis, { status, debug, playing, send, seek, stats, resetStats, reconnect });

// --- Helpers ---

function positionNow(session: TabSession, now: number): number | null {
  if (session.position === null) return null;
  return predictedPosition(
    {
      position: session.position,
      duration: session.duration,
      playbackRate: session.playbackRate,
      setAt: session.readAt,
    },
    session.state === "playing",
    now,
  );
}

function describe(s: TabSession): string {
  const artist = s.artist ? ` — ${s.artist}` : "";
  const length = s.isLive ? "live" : time(s.duration);
  const buttons = [s.canPrevious && "prev", s.canNext && "next", s.canSeek && "seek"].filter(Boolean).join(",");
  const ps = s.spike.positionState;
  const seekable = s.spike.seekable;
  const details = [
    `metadata: ${s.spike.metadataSource}`,
    `position: ${s.spike.positionSource}`,
    s.spike.element,
    s.muted && "MUTED",
    buttons,
    `actions: ${s.spike.actions.join(" ") || "none"}`,
    `positionState: ${ps ? `${time(ps.position)}/${ps.duration === null ? "live" : time(ps.duration)}` : "none"}`,
    `seekable: ${seekable ? `${time(seekable.start)}–${time(seekable.end)}` : "none"}`,
    `audioBytes: ${s.spike.audioBytes ?? "?"}`,
  ].filter(Boolean);
  return `${s.state} "${s.title}"${artist} ${time(s.position)}/${length} [${details.join(", ")}]`;
}

/** The fields that differ between two sessions of a frame (spike fields as `spike.<name>`), to see why one was sent. */
function changes(previous: TabSession, next: TabSession): string[] {
  const differs = (a: unknown, b: unknown) => JSON.stringify(a) !== JSON.stringify(b);
  const skip = new Set(["position", "readAt", "spike"]);
  const skipSpike = new Set(["elementPosition", "audioBytes", "seekable"]);
  const top = (Object.keys(next) as (keyof TabSession)[]).filter((k) => !skip.has(k) && differs(previous[k], next[k]));
  const spike = (Object.keys(next.spike) as (keyof TabSession["spike"])[])
    .filter((k) => !skipSpike.has(k) && differs(previous.spike[k], next.spike[k]))
    .map((k) => `spike.${k}`);
  return [...top, ...spike];
}

function time(seconds: number | null): string {
  if (seconds === null) return "?";
  const whole = Math.floor(seconds);
  return `${Math.floor(whole / 60)}:${String(whole % 60).padStart(2, "0")}`;
}
