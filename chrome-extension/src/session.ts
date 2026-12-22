// What one frame of a tab is playing, built from what the page shows: its media element and its Media Session
// (navigator.mediaSession). Pure functions over plain data, no DOM access, so `node --test` can test them.
// content.ts reads the page and calls these; page-hook.ts uses `readMetadata` too.

export type PlayState = "playing" | "paused";
/** Media Session's own playbackState values. */
export type PlaybackState = "none" | "paused" | "playing";

export interface Artwork {
  src: string;
  sizes?: string;
  type?: string;
}

/** A plain copy of a page's `MediaMetadata` (that object can't be posted between worlds or to the extension). */
export interface MetadataInfo {
  title: string;
  artist: string;
  album: string;
  artwork: Artwork[];
}

/** The last `navigator.mediaSession.setPositionState(...)` the page made, as page-hook.ts saw it. */
export interface PositionStateInfo {
  duration: number | null;
  position: number | null;
  playbackRate: number;
  /** When the page set it (ms since epoch). */
  setAt: number;
}

/** What page-hook.ts (in the page's own JavaScript world) knows about the page's Media Session. */
export interface HookSnapshot {
  metadata: MetadataInfo | null;
  playbackState: PlaybackState;
  /** The actions the page registered a handler for (play, pause, nexttrack, seekto, …). */
  actions: string[];
  positionState: PositionStateInfo | null;
  /** Media elements only the page's world can reach (`isInDocument` is false): not in the page, or in a shadow root.
   * Spotify Web plays the music from one of these. Only ones the page started with play(). */
  detachedMedia: DetachedMedia[];
}

/** A media element page-hook.ts reports, with the id content.ts names it by in commands. */
export interface DetachedMedia extends MediaInfo {
  id: number;
  /** When it last started playing (ms since epoch). */
  lastPlayedAt: number;
}

/** The parts of an HTMLMediaElement a session needs. */
export interface MediaInfo {
  kind: "video" | "audio";
  paused: boolean;
  ended: boolean;
  muted: boolean;
  currentTime: number;
  /** NaN before the media loaded, Infinity for a live stream. */
  duration: number;
  playbackRate: number;
  /** Chrome's `webkitAudioDecodedByteCount`: 0 after playing means the media has no sound. null if unsupported. */
  audioBytes: number | null;
  /** The last seekable range: for a live stream that isn't marked Infinity (Twitch?), it may show what is live. */
  seekable: { start: number; end: number } | null;
}

export interface TabSession {
  title: string;
  artist: string;
  album: string;
  artwork: Artwork[];
  state: PlayState;
  /** The media element is muted (or at volume 0). The tab can still be playing, silently. */
  muted: boolean;
  /** Seconds into the media at `readAt`. */
  position: number | null;
  /** The media's length in seconds; null when unknown or live. */
  duration: number | null;
  isLive: boolean;
  playbackRate: number;
  /** When `position` was read (ms since epoch). */
  readAt: number;
  canPrevious: boolean;
  canNext: boolean;
  canSeek: boolean;
  /** Where the frame is: embedded players run in their own frame. */
  frame: { url: string; isTop: boolean };
  /** Spike only (13.1): where each value came from, to answer the spike's questions. Goes in 13.2. */
  spike: {
    /** Q1: did the isolated content script see the metadata itself, did page-hook.ts? */
    metadataSeenDirectly: boolean;
    metadataSeenByHook: boolean;
    metadataSource: "direct" | "hook" | "none";
    /** Q3: which source gave `position`/`duration`; both are recorded. */
    positionSource: "element" | "positionState" | "none";
    element: "video" | "audio" | "none";
    elementPosition: { position: number; duration: number | null } | null;
    positionState: PositionStateInfo | null;
    playbackState: PlaybackState | "unknown";
    actions: string[];
    audioBytes: number | null;
    seekable: { start: number; end: number } | null;
  };
}

export interface MediaCandidate {
  paused: boolean;
  ended: boolean;
  muted: boolean;
  currentTime: number;
  /** When it last started playing (ms since epoch); 0 if never seen playing. */
  lastPlayedAt: number;
}

/**
 * Which of a page's media elements the session is about: the index in `candidates`, or -1 for none.
 * Audible ones first: playing, then paused (they played; started and not muted). Then silent ones: playing muted
 * (a muted autoplay preview, Spotify's Canvas loop), then paused muted. A paused song beats a muted loop that keeps
 * playing beside it, and a paused YouTube video beats a hover preview. One that never started is left out: every
 * page with an unplayed video would show up. Ties go to the more recent player, then the earlier one in the list.
 */
export function pickMedia(candidates: readonly MediaCandidate[]): number {
  const rank = (c: MediaCandidate) => {
    const playing = !c.paused && !c.ended;
    const started = playing || c.currentTime > 0 || c.lastPlayedAt > 0;
    if (!started) return 0;
    if (!c.muted) return playing ? 4 : 3;
    return playing ? 2 : 1;
  };
  let best = -1;
  for (const [index, candidate] of candidates.entries()) {
    const r = rank(candidate);
    if (r === 0) continue;
    if (best === -1) {
      best = index;
      continue;
    }
    const current = candidates[best]!;
    const rb = rank(current);
    if (r > rb || (r === rb && candidate.lastPlayedAt > current.lastPlayedAt)) best = index;
  }
  return best;
}

/** A plain copy of a MediaMetadata-like object; null when it's missing or says nothing. */
export function readMetadata(
  metadata:
    | {
        title?: string;
        artist?: string;
        album?: string;
        artwork?: ReadonlyArray<{ src: string; sizes?: string; type?: string }>;
      }
    | null
    | undefined,
): MetadataInfo | null {
  if (!metadata) return null;
  const info: MetadataInfo = {
    title: metadata.title ?? "",
    artist: metadata.artist ?? "",
    album: metadata.album ?? "",
    artwork: (metadata.artwork ?? []).map(({ src, sizes, type }) => ({
      src,
      ...(sizes ? { sizes } : {}),
      ...(type ? { type } : {}),
    })),
  };
  if (!info.title && !info.artist && !info.album && info.artwork.length === 0) return null;
  return info;
}

/** The position `state` says the page is at `now`: the position set, plus the time since while playing. */
export function predictedPosition(state: PositionStateInfo, playing: boolean, now: number): number | null {
  if (state.position === null) return null;
  let position = state.position;
  if (playing) position += ((now - state.setAt) / 1000) * state.playbackRate;
  return Math.min(Math.max(position, 0), state.duration ?? Infinity);
}

export interface SessionInput {
  /** `navigator.mediaSession.metadata` as the content script (isolated world) read it. */
  direct: MetadataInfo | null;
  /** What page-hook.ts answered; null if it didn't (no hook in this frame). */
  hook: HookSnapshot | null;
  media: MediaInfo | null;
  pageTitle: string;
  frame: { url: string; isTop: boolean };
  now: number;
}

/**
 * The frame's session, or null when it plays nothing worth showing: no Media Session metadata, and no media element
 * that has started and isn't muted.
 *
 * The media element decides playing/paused and the position when there is one (it's exact and current); otherwise
 * the page's Media Session playbackState and setPositionState are used. Both are recorded in `spike` so the spike
 * can tell which sites need which.
 */
export function buildSession(input: SessionInput): TabSession | null {
  const { direct, hook, media, now } = input;
  const metadata = direct ?? hook?.metadata ?? null;
  const started = media !== null && (!media.paused || media.currentTime > 0);
  // A muted video without Media Session metadata is a preview (search results, feeds, hover previews): Chrome only
  // lets a page autoplay muted, and a real player sets metadata.
  if (!metadata && (!started || media?.muted)) return null;

  const actions = hook?.actions ?? [];
  const playbackState = hook?.playbackState ?? "unknown";
  const state: PlayState = media
    ? media.paused || media.ended
      ? "paused"
      : "playing"
    : playbackState === "playing"
      ? "playing"
      : "paused";

  const elementPosition = media
    ? { position: media.currentTime, duration: Number.isFinite(media.duration) ? media.duration : null }
    : null;
  const positionState = hook?.positionState ?? null;

  let position: number | null = null;
  let duration: number | null = null;
  let playbackRate = 1;
  let positionSource: TabSession["spike"]["positionSource"] = "none";
  if (media && elementPosition) {
    position = elementPosition.position;
    duration = elementPosition.duration;
    playbackRate = media.playbackRate;
    positionSource = "element";
  } else if (positionState) {
    position = predictedPosition(positionState, state === "playing", now);
    duration = positionState.duration;
    playbackRate = positionState.playbackRate;
    positionSource = "positionState";
  }
  const isLive = media ? media.duration === Infinity : positionState?.duration === Infinity;
  if (duration === Infinity) duration = null;

  return {
    title: metadata?.title || input.pageTitle,
    artist: metadata?.artist ?? "",
    album: metadata?.album ?? "",
    artwork: metadata?.artwork ?? [],
    state,
    muted: media?.muted ?? false,
    position,
    duration,
    isLive,
    playbackRate,
    readAt: now,
    canPrevious: actions.includes("previoustrack"),
    canNext: actions.includes("nexttrack"),
    canSeek: (duration !== null && media !== null) || actions.includes("seekto"),
    frame: input.frame,
    spike: {
      metadataSeenDirectly: direct !== null,
      metadataSeenByHook: hook?.metadata != null,
      metadataSource: direct ? "direct" : hook?.metadata ? "hook" : "none",
      positionSource,
      element: media?.kind ?? "none",
      elementPosition,
      positionState,
      playbackState,
      actions,
      audioBytes: media?.audioBytes ?? null,
      seekable: media?.seekable ?? null,
    },
  };
}

/**
 * Whether `next` is the same playback as `previous`, moved on as expected: then there's nothing to send.
 * Everything must match except the position, which may be within `tolerance` seconds of where `previous` predicts
 * it is at `next.readAt` (a playing position moves; a paused one stays). The same idea as the helper's
 * `MediaSession.stamped(at:previous:)`: steady playback sends nothing, a seek, pause or new track does.
 */
export function sameSession(previous: TabSession | null, next: TabSession | null, tolerance = 1.5): boolean {
  if (previous === null || next === null) return previous === next;
  if (comparable(previous) !== comparable(next)) return false;
  if (previous.position === null || next.position === null) return previous.position === next.position;
  const elapsed = previous.state === "playing" ? ((next.readAt - previous.readAt) / 1000) * previous.playbackRate : 0;
  const expected = Math.min(previous.position + elapsed, previous.duration ?? Infinity);
  return Math.abs(next.position - expected) < tolerance;
}

/** Everything that must be equal for two sessions to be the same, as one string. */
function comparable(session: TabSession): string {
  const { position: _position, readAt: _readAt, frame, duration, spike, ...rest } = session;
  // The frame's URL changes on its own (YouTube adds &index=… after a track change), and the service worker knows the
  // tab's URL anyway: only whether it's the top frame counts.
  const isTop = frame.isTop;
  // Whole seconds: YouTube Music's setPositionState gives the length as 181 one time and 180.9 the next.
  const seconds = duration === null ? null : Math.round(duration);
  // The element's position and decoded audio grow while playing, and the page's position state is set again and again
  // (YouTube Music: every ~20 s, its length jittering): none of that is a change. When the position state is the
  // position's source, a real change shows in `position` and `duration` anyway.
  const {
    elementPosition: _element,
    audioBytes: _audio,
    seekable: _seekable,
    positionState: _state,
    ...spikeRest
  } = spike;
  return JSON.stringify({ ...rest, isTop, seconds, spike: spikeRest });
}
