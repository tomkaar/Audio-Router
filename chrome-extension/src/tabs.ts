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

/** A tab's session in Arlowe Audio Router's shape; the spike fields stay behind. */
export function toWire(tabId: number, session: TabSession, url?: string): WireSession {
  const wire: WireSession = {
    tabId,
    title: session.title,
    artist: session.artist,
    album: session.album,
    artwork: session.artwork.map(({ src, sizes }) => (sizes ? { src, sizes } : { src })),
    state: session.state,
    readAt: Math.round(session.readAt),
    isLive: session.isLive,
    muted: session.muted,
    canPrevious: session.canPrevious,
    canNext: session.canNext,
    canSeek: session.canSeek,
  };
  if (session.position !== null) wire.position = session.position;
  if (session.duration !== null) wire.duration = session.duration;
  if (url) wire.url = url;
  return wire;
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

/** How long to wait before reconnecting to the host after the `attempt`-th failure in a row (0 = the first): 1 s,
 * doubling, at most a minute. */
export function reconnectDelay(attempt: number): number {
  return Math.min(1000 * 2 ** attempt, 60_000);
}
