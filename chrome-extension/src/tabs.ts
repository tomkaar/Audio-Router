// From the frames' sessions to what Arlowe Audio Router gets: one session per tab, in the shape of
// `PUT /v1/browsers/{id}/sessions` (web/openapi.yaml). Pure, so `node --test` can test it.
//
// Why one per tab: a tab can have several frames with a player (search results with previews, a page with two embeds).
// The panel shows a tab once, and a command for the tab goes to the frame it shows.

import type { TabSession } from "./session.ts";

export interface FrameEntry {
  session: TabSession | null;
  /** When the frame's last session arrived (ms since epoch). */
  receivedAt: number;
}

export interface TabEntry {
  frames: Map<number, FrameEntry>;
  /** The tab's address, from the last message's sender (needs the "tabs" permission). */
  url?: string;
}

/** Per-field caps on what we forward to the native host. A webpage can set a MediaSession title or artwork URL
 * of any size; without these caps one oversized field can push the whole sessions list over the app's 64 KiB
 * HTTP body limit (making the update fail for every tab) or the native-messaging 1 MiB frame limit (killing
 * the whole profile's connection). See `sendSessions` in background.ts for the per-message cap on top. */
export const MAX_TEXT_CHARS = 1024;
export const MAX_URL_CHARS = 2048;
export const MAX_ARTWORK_ENTRIES = 4;
export const MAX_SIZES_CHARS = 128;
// Match maxBrowserSeconds in the macOS app's BrowserRoutes.swift.
const MAX_PLAYBACK_SECONDS = 7 * 24 * 60 * 60;

/** One tab's session as Arlowe Audio Router takes it (API.PutBrowserSession). Optional fields are left out when unknown. */
export interface WireSession {
  tabId: number;
  title: string;
  artist: string;
  album: string;
  artwork: { src: string; sizes?: string }[];
  state: "playing" | "paused";
  position?: number;
  duration?: number;
  readAt: number;
  isLive: boolean;
  muted: boolean;
  canPrevious: boolean;
  canNext: boolean;
  canSeek: boolean;
  url?: string;
}

/**
 * The frame a tab is about: playing and unmuted first, then playing but muted, then paused; among equals the one
 * heard from last. null when no frame has a session.
 */
export function pickFrame(frames: ReadonlyMap<number, FrameEntry>): { frameId: number; session: TabSession } | null {
  const rank = (session: TabSession) => (session.state === "playing" ? (session.muted ? 2 : 3) : 1);
  let best: { frameId: number; session: TabSession; receivedAt: number } | null = null;
  for (const [frameId, { session, receivedAt }] of frames) {
    if (!session) continue;
    if (
      !best ||
      rank(session) > rank(best.session) ||
      (rank(session) === rank(best.session) && receivedAt > best.receivedAt)
    ) {
      best = { frameId, session, receivedAt };
    }
  }
  return best && { frameId: best.frameId, session: best.session };
}

/** A tab's session in Arlowe Audio Router's shape; the spike fields stay behind. Every page-controlled
 * string is clipped and the artwork list is bounded, so one oversized field can't break the sessions list. */
export function toWire(tabId: number, session: TabSession, url?: string): WireSession {
  const wire: WireSession = {
    tabId,
    title: clip(session.title, MAX_TEXT_CHARS),
    artist: clip(session.artist, MAX_TEXT_CHARS),
    album: clip(session.album, MAX_TEXT_CHARS),
    artwork: clipArtwork(session.artwork),
    state: session.state,
    readAt: Math.round(session.readAt),
    isLive: session.isLive,
    muted: session.muted,
    canPrevious: session.canPrevious,
    canNext: session.canNext,
    canSeek: session.canSeek,
  };
  // Leave unsupported timings unknown so the rest of the session list can still update.
  if (isValidPlaybackTime(session.position)) wire.position = session.position;
  if (isValidPlaybackTime(session.duration)) wire.duration = session.duration;
  if (url && url.length <= MAX_URL_CHARS) wire.url = url;
  return wire;
}

function isValidPlaybackTime(seconds: number | null): seconds is number {
  return seconds !== null && Number.isFinite(seconds) && seconds >= 0 && seconds <= MAX_PLAYBACK_SECONDS;
}

function clip(s: string, max: number): string {
  return s.length > max ? s.slice(0, max) : s;
}

function clipArtwork(items: readonly { src: string; sizes?: string | null }[]): { src: string; sizes?: string }[] {
  const out: { src: string; sizes?: string }[] = [];
  for (const { src, sizes } of items) {
    if (out.length >= MAX_ARTWORK_ENTRIES) break;
    if (src.length > MAX_URL_CHARS) continue;                 // whole entry dropped, not clipped
    const entry: { src: string; sizes?: string } = { src };
    if (sizes) entry.sizes = clip(sizes, MAX_SIZES_CHARS);
    out.push(entry);
  }
  return out;
}

/** Every tab with a session, one each, by tab ID (a stable order, so an unchanged list compares equal). */
export function wireSessions(tabs: ReadonlyMap<number, TabEntry>): WireSession[] {
  const list: WireSession[] = [];
  for (const [tabId, tab] of tabs) {
    const picked = pickFrame(tab.frames);
    if (picked) list.push(toWire(tabId, picked.session, tab.url));
  }
  return list.sort((a, b) => a.tabId - b.tabId);
}

/** The PUT body cap. Arlowe Audio Router's HTTP server (HTTPRequestParser.maxBodyBytes) refuses bodies over
 * 64 KiB; 48 KiB leaves a margin for request headers and the `{"sessions":…}` wrapper. The per-field caps in
 * `toWire` already keep legitimate traffic well under this; this cap only engages when many tabs with large
 * payloads add up. */
export const MAX_BODY_BYTES = 48 * 1024;

/** The largest list of `sessions` whose `{"sessions":…}` body fits within `maxBytes`. Drops the biggest
 * entries first and preserves tab-ID order among the rest; empty if no entry fits. Pure (so the unit test
 * doesn't need the service worker). */
export function fitBodyLimit(sessions: readonly WireSession[], maxBytes: number = MAX_BODY_BYTES): WireSession[] {
  const encoder = new TextEncoder();
  const bodyBytes = (list: readonly WireSession[]): number => encoder.encode(JSON.stringify({ sessions: list })).length;
  if (bodyBytes(sessions) <= maxBytes) return [...sessions];
  const sized = sessions.map((s) => ({ s, size: encoder.encode(JSON.stringify(s)).length })).sort((a, b) => b.size - a.size);
  while (sized.length > 0 && bodyBytes(sized.map((x) => x.s)) > maxBytes) sized.shift();
  const kept = new Set(sized.map((x) => x.s.tabId));
  return sessions.filter((s) => kept.has(s.tabId));
}

/** How long to wait before reconnecting to the host after the `attempt`-th failure in a row (0 = the first): 1 s,
 * doubling, at most a minute. */
export function reconnectDelay(attempt: number): number {
  return Math.min(1000 * 2 ** attempt, 60_000);
}

export interface DebounceDecision {
  /** Call the flush function now; the caller clears `firstPendingAt`. */
  action: "flush" | "wait";
  /** Milliseconds to wait before firing (`action: "wait"` only); always ≥ 1. */
  delay: number;
}

/** Decide what the debounced send should do right now. Returns "flush" when `maxSettleMs` has passed since
 * `firstPendingAt`, otherwise "wait" with a delay capped so the next tick arrives at the max-wait boundary.
 * Pulled out of `background.ts` so the max-wait math (CWE-400 defence against a single tab resetting the
 * shared timer forever) is unit-testable without faking timers.
 *
 * `firstPendingAt` is the time of the first pending change in this batch (undefined if there is none yet).
 */
export function debounceDecision(
  now: number,
  firstPendingAt: number | undefined,
  settleMs: number,
  maxSettleMs: number,
): DebounceDecision {
  const start = firstPendingAt ?? now;
  const elapsed = Math.max(0, now - start);
  if (elapsed >= maxSettleMs) return { action: "flush", delay: 0 };
  const remainingToCap = maxSettleMs - elapsed;
  return { action: "wait", delay: Math.max(1, Math.min(settleMs, remainingToCap)) };
}
