// Tests for src/session.ts. Run with `npm test` (plain `node --test`: Node strips the types, no build step).

import assert from "node:assert/strict";
import { test } from "node:test";

import {
  buildSession,
  pickMedia,
  predictedPosition,
  readMetadata,
  sameSession,
  type HookSnapshot,
  type MediaCandidate,
  type MediaInfo,
  type SessionInput,
} from "../src/session.ts";

const T0 = 1_000_000;

const candidate = (overrides: Partial<MediaCandidate> = {}): MediaCandidate => ({
  paused: true,
  ended: false,
  muted: false,
  currentTime: 0,
  lastPlayedAt: 0,
  ...overrides,
});

const media = (overrides: Partial<MediaInfo> = {}): MediaInfo => ({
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
});

const hook = (overrides: Partial<HookSnapshot> = {}): HookSnapshot => ({
  metadata: { title: "Song", artist: "Artist", album: "Album", artwork: [] },
  playbackState: "playing",
  actions: ["play", "pause", "previoustrack", "nexttrack", "seekto"],
  positionState: null,
  detachedMedia: [],
  ...overrides,
});

const input = (overrides: Partial<SessionInput> = {}): SessionInput => ({
  direct: null,
  hook: null,
  media: null,
  pageTitle: "Page title",
  frame: { url: "https://example.com/", isTop: true },
  now: T0,
  ...overrides,
});

// --- pickMedia ---

test("pickMedia: nothing started is nothing", () => {
  assert.equal(pickMedia([]), -1);
  assert.equal(pickMedia([candidate(), candidate()]), -1);
});

test("pickMedia: playing and audible beats paused and audible beats playing muted", () => {
  const paused = candidate({ currentTime: 10, lastPlayedAt: T0 + 5 });
  const mutedPreview = candidate({ paused: false, muted: true, lastPlayedAt: T0 + 9 });
  const audible = candidate({ paused: false, lastPlayedAt: T0 });
  assert.equal(pickMedia([paused, mutedPreview, audible]), 2);
  // Spotify Web paused, its Canvas loop still playing muted: the song stays the session.
  assert.equal(pickMedia([paused, mutedPreview]), 0);
  // Silent ones only: the playing one.
  const mutedPaused = candidate({ muted: true, currentTime: 3, lastPlayedAt: T0 + 9 });
  assert.equal(pickMedia([mutedPaused, mutedPreview]), 1);
});

test("pickMedia: among paused ones, the most recently played; ties keep document order", () => {
  const older = candidate({ currentTime: 5, lastPlayedAt: T0 });
  const newer = candidate({ currentTime: 5, lastPlayedAt: T0 + 1 });
  assert.equal(pickMedia([older, newer]), 1);
  assert.equal(pickMedia([candidate({ currentTime: 1 }), candidate({ currentTime: 2 })]), 0);
});

test("pickMedia: an ended element counts as paused", () => {
  const ended = candidate({ paused: false, ended: true, currentTime: 200, lastPlayedAt: T0 + 9 });
  const playing = candidate({ paused: false, lastPlayedAt: T0 });
  assert.equal(pickMedia([ended, playing]), 1);
});

// --- readMetadata ---

test("readMetadata: a plain copy; empty metadata is none", () => {
  assert.equal(readMetadata(null), null);
  assert.equal(readMetadata({ title: "", artist: "", album: "", artwork: [] }), null);
  assert.deepEqual(readMetadata({ title: "T", artwork: [{ src: "https://x/a.jpg", sizes: "96x96", type: "" }] }), {
    title: "T",
    artist: "",
    album: "",
    artwork: [{ src: "https://x/a.jpg", sizes: "96x96" }],
  });
});

// --- predictedPosition ---

test("predictedPosition: moves on while playing, at the rate, within the duration", () => {
  const state = { position: 10, duration: 20, playbackRate: 2, setAt: T0 };
  assert.equal(predictedPosition(state, true, T0 + 3000), 16);
  assert.equal(predictedPosition(state, false, T0 + 3000), 10);
  assert.equal(predictedPosition(state, true, T0 + 60_000), 20);
});

// --- buildSession ---

test("buildSession: nothing when there's no metadata and no started media", () => {
  assert.equal(buildSession(input()), null);
  assert.equal(buildSession(input({ media: media({ paused: true, currentTime: 0 }) })), null);
  assert.equal(buildSession(input({ hook: hook({ metadata: null }) })), null);
});

test("buildSession: a playing element without metadata uses the page title", () => {
  const session = buildSession(input({ media: media() }))!;
  assert.equal(session.title, "Page title");
  assert.equal(session.state, "playing");
  assert.equal(session.position, 30);
  assert.equal(session.duration, 200);
  assert.equal(session.canSeek, true);
  assert.equal(session.canNext, false);
  assert.equal(session.spike.positionSource, "element");
  assert.equal(session.spike.metadataSource, "none");
});

test("buildSession: the metadata read directly wins over the hook's, both are recorded", () => {
  const direct = { title: "Direct", artist: "", album: "", artwork: [] };
  const session = buildSession(input({ direct, hook: hook(), media: media() }))!;
  assert.equal(session.title, "Direct");
  assert.equal(session.spike.metadataSource, "direct");
  assert.equal(session.spike.metadataSeenDirectly, true);
  assert.equal(session.spike.metadataSeenByHook, true);

  const viaHook = buildSession(input({ hook: hook(), media: media() }))!;
  assert.equal(viaHook.title, "Song");
  assert.equal(viaHook.spike.metadataSource, "hook");
  assert.equal(viaHook.canPrevious && viaHook.canNext, true);
});

test("buildSession: the element decides the state, not the page's playbackState", () => {
  const session = buildSession(input({ hook: hook({ playbackState: "playing" }), media: media({ paused: true }) }))!;
  assert.equal(session.state, "paused");
  assert.equal(session.spike.playbackState, "playing");
});

test("buildSession: without an element, playbackState and the predicted position state", () => {
  const positionState = { position: 50, duration: 180, playbackRate: 1, setAt: T0 - 4000 };
  const session = buildSession(input({ hook: hook({ positionState }) }))!;
  assert.equal(session.state, "playing");
  assert.equal(session.position, 54);
  assert.equal(session.duration, 180);
  assert.equal(session.spike.positionSource, "positionState");
  assert.equal(session.spike.element, "none");

  const none = buildSession(input({ hook: hook({ playbackState: "none" }) }))!;
  assert.equal(none.state, "paused");
  assert.equal(none.position, null);
  assert.equal(none.spike.positionSource, "none");
});

test("buildSession: a live stream has no duration and can't seek by element", () => {
  const session = buildSession(input({ media: media({ duration: Infinity }) }))!;
  assert.equal(session.isLive, true);
  assert.equal(session.duration, null);
  assert.equal(session.canSeek, false);
  const loading = buildSession(input({ media: media({ duration: NaN }) }))!;
  assert.equal(loading.isLive, false);
  assert.equal(loading.duration, null);
});

test("buildSession: a muted video without metadata is a preview, not a session; with metadata it's kept", () => {
  assert.equal(buildSession(input({ media: media({ muted: true }) })), null);
  const withMetadata = buildSession(input({ hook: hook(), media: media({ muted: true }) }))!;
  assert.equal(withMetadata.muted, true);
  assert.equal(buildSession(input({ media: media() }))!.muted, false);
});

// --- sameSession ---

test("sameSession: steady playback is the same; a seek, a pause or a new track is not", () => {
  const first = buildSession(input({ hook: hook(), media: media({ currentTime: 30 }) }))!;
  const later = (overrides: Partial<MediaInfo>, h = hook(), now = T0 + 10_000) =>
    buildSession(input({ hook: h, media: media(overrides), now }));

  assert.equal(sameSession(first, later({ currentTime: 40.4, audioBytes: 9000 })), true);
  assert.equal(sameSession(first, later({ currentTime: 40, muted: true })), false, "mute");
  assert.equal(sameSession(first, later({ currentTime: 90 })), false, "seek");
  assert.equal(sameSession(first, later({ currentTime: 40, paused: true })), false, "pause");
  const newTrack = hook({ metadata: { title: "Next", artist: "Artist", album: "Album", artwork: [] } });
  assert.equal(sameSession(first, later({ currentTime: 40 }, newTrack)), false, "new track");
});

test("sameSession: a paused position stays put", () => {
  const paused = (currentTime: number, now: number) =>
    buildSession(input({ media: media({ paused: true, currentTime }), now }));
  assert.equal(sameSession(paused(30, T0), paused(30, T0 + 60_000)), true);
  assert.equal(sameSession(paused(30, T0), paused(45, T0 + 60_000)), false);
});

test("sameSession: a new position state set every second is the same playback", () => {
  const at = (position: number, now: number) =>
    buildSession(
      input({ hook: hook({ positionState: { position, duration: 180, playbackRate: 1, setAt: now } }), now }),
    );
  assert.equal(sameSession(at(10, T0), at(15, T0 + 5000)), true);
});

test("sameSession: a new frame URL alone is no change", () => {
  const at = (url: string) => buildSession(input({ media: media(), frame: { url, isTop: true } }));
  assert.equal(sameSession(at("https://youtube.com/watch?v=a"), at("https://youtube.com/watch?v=a&index=6")), true);
});

test("sameSession: the page setting its position state again, with a jittering length, is no change", () => {
  // YouTube Music: the element gives the position, and setPositionState is called every ~20 s with 181 or 180.9.
  const at = (duration: number, now: number) =>
    buildSession(
      input({
        hook: hook({ positionState: { position: (now - T0) / 1000, duration, playbackRate: 1, setAt: now } }),
        media: media({ currentTime: (now - T0) / 1000, duration: 181 }),
        now,
      }),
    );
  assert.equal(sameSession(at(181, T0), at(180.9, T0 + 20_000)), true);
});

test("sameSession: null only equals null", () => {
  const session = buildSession(input({ media: media() }));
  assert.equal(sameSession(null, null), true);
  assert.equal(sameSession(session, null), false);
  assert.equal(sameSession(null, session), false);
});
