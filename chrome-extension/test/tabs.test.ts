// Tests for src/tabs.ts. Run with `npm test`.

import assert from "node:assert/strict";
import { test } from "node:test";

import { buildSession, type MediaInfo, type TabSession } from "../src/session.ts";
import {
  debounceDecision,
  fitBodyLimit,
  MAX_ARTWORK_ENTRIES,
  MAX_BODY_BYTES,
  MAX_SIZES_CHARS,
  MAX_TEXT_CHARS,
  MAX_URL_CHARS,
  pickFrame,
  reconnectDelay,
  toWire,
  wireSessions,
  type FrameEntry,
  type TabEntry,
  type WireSession,
} from "../src/tabs.ts";

const T0 = 1_000_000;

function session(overrides: Partial<MediaInfo> = {}, title = "Song"): TabSession {
  const media: MediaInfo = {
    kind: "video",
    paused: false,
    ended: false,
    muted: false,
    currentTime: 30,
    duration: 200,
    playbackRate: 1,
    audioBytes: 1000,
    seekable: null,
    ...overrides,
  };
  return buildSession({
    direct: {
      title,
      artist: "Artist",
      album: "",
      artwork: [{ src: "https://x/a.jpg", sizes: "300x300" }, { src: "https://x/b.jpg" }],
    },
    hook: null,
    media,
    pageTitle: "Page",
    frame: { url: "https://example.com/", isTop: true },
    now: T0,
  })!;
}

const frames = (...entries: [number, TabSession | null, number][]): Map<number, FrameEntry> =>
  new Map(entries.map(([id, s, receivedAt]) => [id, { session: s, receivedAt }]));

test("pickFrame: playing and unmuted beats playing muted beats paused", () => {
  const picked = pickFrame(
    frames([0, session({ paused: true }), T0 + 9], [1, session({ muted: true }), T0 + 8], [2, session(), T0]),
  );
  assert.equal(picked?.frameId, 2);
  assert.equal(
    pickFrame(frames([0, session({ paused: true }), T0 + 9], [1, session({ muted: true }), T0]))?.frameId,
    1,
  );
});

test("pickFrame: among equals the one heard from last; frames that ended don't count", () => {
  assert.equal(
    pickFrame(frames([0, session({ paused: true }), T0], [5, session({ paused: true }), T0 + 1]))?.frameId,
    5,
  );
  assert.equal(pickFrame(frames([0, null, T0 + 9], [3, session({ paused: true }), T0]))?.frameId, 3);
  assert.equal(pickFrame(frames([0, null, T0])), null);
});

test("toWire: Arlowe Audio Router's fields only, unknown ones left out", () => {
  const wire = toWire(12, session({ duration: Infinity }), "https://www.twitch.tv/x");
  assert.deepEqual(wire, {
    tabId: 12,
    title: "Song",
    artist: "Artist",
    album: "",
    artwork: [{ src: "https://x/a.jpg", sizes: "300x300" }, { src: "https://x/b.jpg" }],
    state: "playing",
    position: 30,
    readAt: T0,
    isLive: true,
    muted: false,
    canPrevious: false,
    canNext: false,
    canSeek: false,
    url: "https://www.twitch.tv/x",
  });
  assert.equal("spike" in wire, false);
  assert.equal("duration" in wire, false); // live: no length
  assert.equal("url" in toWire(1, session()), false);
});

test("wireSessions: one per tab with a session, by tab ID", () => {
  const tabs = new Map<number, TabEntry>([
    [30, { frames: frames([0, session({}, "Thirty"), T0]) }],
    [
      7,
      {
        frames: frames([0, session({ muted: true }, "Preview"), T0], [4, session({}, "Embed"), T0]),
        url: "https://a/",
      },
    ],
    [9, { frames: frames([0, null, T0]) }],
  ]);
  const list = wireSessions(tabs);
  assert.deepEqual(
    list.map((s) => [s.tabId, s.title, s.url]),
    [
      [7, "Embed", "https://a/"],
      [30, "Thirty", undefined],
    ],
  );
});

test("wireSessions: omits unsupported timings and keeps every tab in the batch", () => {
  const maxSeconds = 7 * 24 * 60 * 60;
  const tabs = new Map<number, TabEntry>([
    [1, { frames: frames([0, session({ currentTime: 30, duration: maxSeconds + 1 }), T0]) }],
    [2, { frames: frames([0, session({ currentTime: maxSeconds + 1, duration: maxSeconds }), T0]) }],
    [3, { frames: frames([0, session({ currentTime: 0 }, "Other tab"), T0]) }],
  ]);
  assert.deepEqual(
    wireSessions(tabs).map(({ tabId, duration, position }) => ({ tabId, duration, position })),
    [
      { tabId: 1, duration: undefined, position: 30 },
      { tabId: 2, duration: maxSeconds, position: undefined },
      { tabId: 3, duration: 200, position: 0 },
    ],
  );
});

test("toWire: omits negative and non-finite timings", () => {
  for (const seconds of [-1, Number.NaN, Infinity]) {
    const wire = toWire(1, { ...session(), position: seconds, duration: seconds });
    assert.equal("position" in wire, false);
    assert.equal("duration" in wire, false);
  }
});

test("reconnectDelay: 1 s, doubling, at most a minute", () => {
  assert.deepEqual([0, 1, 2, 3, 5, 6, 10].map(reconnectDelay), [1000, 2000, 4000, 8000, 32_000, 60_000, 60_000]);
});

test("toWire: clips overlong strings and bounds artwork so one tab can't blow the message budget", () => {
  const huge = "x".repeat(MAX_TEXT_CHARS + 500);
  const hugeUrl = "https://example.com/" + "a".repeat(MAX_URL_CHARS);
  const artwork = Array.from({ length: MAX_ARTWORK_ENTRIES + 3 }, (_, i) => ({
    src: `https://x/art/${i}.jpg`,
    sizes: "x".repeat(MAX_SIZES_CHARS + 50),
  }));
  artwork.push({ src: hugeUrl, sizes: "1x1" });                                           // oversized src: dropped

  const wire = toWire(1, session({}, huge));
  assert.equal(wire.title.length, MAX_TEXT_CHARS);
  assert.equal(wire.title, "x".repeat(MAX_TEXT_CHARS));

  const session2 = { ...session(), artwork, title: "ok", artist: huge, album: huge } as TabSession;
  const wire2 = toWire(2, session2);
  assert.equal(wire2.artist.length, MAX_TEXT_CHARS);
  assert.equal(wire2.album.length, MAX_TEXT_CHARS);
  assert.equal(wire2.artwork.length, MAX_ARTWORK_ENTRIES);
  for (const a of wire2.artwork) assert.ok((a.sizes?.length ?? 0) <= MAX_SIZES_CHARS);
  assert.ok(!wire2.artwork.some((a) => a.src === hugeUrl), "entry with oversized src should be dropped");

  // An oversized tab URL is dropped entirely (not clipped: a sliced URL is a lie).
  const wire3 = toWire(3, session(), hugeUrl);
  assert.equal("url" in wire3, false);
});

test("fitBodyLimit: fits when small, drops biggest entries first to stay within the cap", () => {
  const small: WireSession[] = [1, 2, 3].map((tabId) => toWire(tabId, session()));
  assert.deepEqual(
    fitBodyLimit(small).map((s) => s.tabId),
    [1, 2, 3],
  );

  // One fat entry that alone pushes the body over 500 bytes; smaller entries stay.
  const fat = toWire(99, {
    ...session({}, "F".repeat(MAX_TEXT_CHARS)),
    artist: "A".repeat(MAX_TEXT_CHARS),
  } as TabSession);
  const mixed: WireSession[] = [...small, fat];
  const trimmed = fitBodyLimit(mixed, 500);
  assert.ok(!trimmed.some((s) => s.tabId === 99), "fat entry should be dropped first");
  assert.ok(trimmed.length < mixed.length);
  assert.ok(new TextEncoder().encode(JSON.stringify({ sessions: trimmed })).length <= 500);

  // A single entry over the whole cap yields an empty list rather than blocking anyone.
  const onlyFat = fitBodyLimit([fat], 500);
  assert.deepEqual(onlyFat, []);
});

test("debounceDecision: first schedule waits the full settle window", () => {
  const d = debounceDecision(1_000, undefined, 500, 2000);
  assert.equal(d.action, "wait");
  assert.equal(d.delay, 500);
});

test("debounceDecision: resets within the window still wait, capped by the remaining max-wait budget", () => {
  // First change at t=1000; a later schedule at t=1600 is still fine for a fresh 500 ms wait (600 ms in, 1400 left).
  assert.deepEqual(debounceDecision(1600, 1000, 500, 2000), { action: "wait", delay: 500 });
  // Close to the cap: only 200 ms left, so the delay is clipped to 200 rather than the usual 500.
  assert.deepEqual(debounceDecision(2800, 1000, 500, 2000), { action: "wait", delay: 200 });
  // Minimum delay is 1 so setTimeout can't be called with 0 or a negative value.
  assert.deepEqual(debounceDecision(2999, 1000, 500, 2000), { action: "wait", delay: 1 });
});

test("debounceDecision: flushes once max-wait has elapsed, no matter how fast resets come in", () => {
  // CWE-400 defence: a spammy tab resetting the shared debouncer must not block every other tab forever.
  assert.deepEqual(debounceDecision(3000, 1000, 500, 2000), { action: "flush", delay: 0 });
  assert.deepEqual(debounceDecision(10_000, 1000, 500, 2000), { action: "flush", delay: 0 });
});

test("fitBodyLimit: a realistic list stays untouched under the real body cap", () => {
  const list: WireSession[] = Array.from({ length: 10 }, (_, i) => toWire(i, session()));
  const trimmed = fitBodyLimit(list);
  assert.equal(trimmed.length, list.length);
  assert.ok(new TextEncoder().encode(JSON.stringify({ sessions: trimmed })).length <= MAX_BODY_BYTES);
});
