// Runs in the page's own JavaScript world ("world": "MAIN"), at document_start: before any of the page's scripts.
//
// Why: a page tells Chrome what it plays through navigator.mediaSession: metadata, playbackState,
// setPositionState(), and setActionHandler("nexttrack", fn) for its own next/previous buttons. An extension has no
// API to press those buttons. So this script wraps the Media Session methods once, before the page uses them: each
// wrapper calls the original (the page and Chrome's own media controls work as before) and keeps a copy of what the
// page set. content.ts asks for that copy, and asks to run a handler, through window.postMessage.
//
// It also wraps HTMLMediaElement.prototype.play (13.3), to see media elements content.ts can't: ones the page never
// adds to the document (Spotify Web plays from `new Audio()`), or keeps in a shadow root. Their events don't reach
// the document, so content.ts never hears of them; only the page's world holds them. The hook reports them in its
// snapshot and plays, pauses and seeks them for content.ts.
//
// No chrome.* APIs here: the page's world has none. And nothing global is added: the bundle is one IIFE.

import { HOOK_TAG, isTagged, type FromHook, type MediaAction, type ToHook } from "./messages.ts";
import { isInDocument, MEDIA_EVENTS, mediaInfo } from "./media.ts";
import { readMetadata, type DetachedMedia, type HookSnapshot, type PositionStateInfo } from "./session.ts";

/** At most this many played elements are watched; the oldest is let go. A page plays from one or two. */
const MAX_TRACKED = 8;

// Tell content.ts that something changed, once per task however many changes the page made in a row.
let notifyQueued = false;
function notify() {
  if (notifyQueued) return;
  notifyQueued = true;
  queueMicrotask(() => {
    notifyQueued = false;
    post({ tag: HOOK_TAG, dir: "fromHook", type: "changed" });
  });
}

const session = typeof navigator !== "undefined" ? navigator.mediaSession : undefined;
const mediaSession = session && typeof MediaSession !== "undefined" ? hookMediaSession(MediaSession.prototype) : null;
const played = typeof HTMLMediaElement !== "undefined" ? hookPlay(HTMLMediaElement.prototype) : null;

// --- Media Session ---

function hookMediaSession(proto: MediaSession) {
  const handlers = new Map<MediaSessionAction, MediaSessionActionHandler>();
  let positionState: PositionStateInfo | null = null;

  const originalSetActionHandler = proto.setActionHandler;
  proto.setActionHandler = function (action: MediaSessionAction, handler: MediaSessionActionHandler | null) {
    // The original first: it throws for an action this Chrome doesn't support, and then nothing is kept.
    const result = originalSetActionHandler.call(this, action, handler);
    if (handler) handlers.set(action, handler);
    else handlers.delete(action);
    notify();
    return result;
  };

  const originalSetPositionState = proto.setPositionState;
  proto.setPositionState = function (state?: MediaPositionState) {
    // The original validates (position past the duration, negative rate, …) and throws: nothing is kept then.
    const result = originalSetPositionState.call(this, state);
    positionState =
      state && state.duration !== undefined
        ? {
            duration: state.duration,
            position: state.position ?? 0,
            playbackRate: state.playbackRate ?? 1,
            setAt: Date.now(),
          }
        : null; // setPositionState() with nothing clears it
    notify();
    return result;
  };

  // metadata and playbackState are accessor properties on the prototype: wrap the setters to notice changes.
  for (const property of ["metadata", "playbackState"] as const) {
    const descriptor = Object.getOwnPropertyDescriptor(proto, property);
    if (!descriptor?.get || !descriptor.set) continue;
    const { get, set } = descriptor;
    Object.defineProperty(proto, property, {
      configurable: true,
      enumerable: descriptor.enumerable ?? true,
      get,
      set(value: unknown) {
        set.call(this, value);
        notify();
      },
    });
  }

  return { handlers, positionState: () => positionState };
}

// --- Media elements the page plays ---

function hookPlay(proto: HTMLMediaElement) {
  /** The elements the page called play() on, the most recent last. */
  const tracked: HTMLMediaElement[] = [];
  const ids = new WeakMap<HTMLMediaElement, number>();
  const lastPlayedAt = new WeakMap<HTMLMediaElement, number>();
  let nextId = 1;

  // One listener for all of them: a played element's own events, which never reach the document if it isn't in it.
  const onEvent = (event: Event) => {
    const element = event.target as HTMLMediaElement;
    if (event.type === "play" || event.type === "playing") lastPlayedAt.set(element, Date.now());
    notify();
  };

  const track = (element: HTMLMediaElement) => {
    lastPlayedAt.set(element, Date.now());
    const index = tracked.indexOf(element);
    if (index !== -1) {
      tracked.splice(index, 1);
      tracked.push(element);
      return;
    }
    ids.set(element, nextId++);
    for (const type of MEDIA_EVENTS) element.addEventListener(type, onEvent);
    tracked.push(element);
    if (tracked.length > MAX_TRACKED) {
      const oldest = tracked.shift()!;
      for (const type of MEDIA_EVENTS) oldest.removeEventListener(type, onEvent);
    }
  };

  const originalPlay = proto.play;
  proto.play = function (this: HTMLMediaElement) {
    // Watched before the original runs, so its play event is heard. Never throws: the page's play() stays its own.
    try {
      track(this);
    } catch {
      // nothing: the page plays as before
    }
    return originalPlay.call(this);
  };

  return {
    /** The played elements content.ts can't see itself (the others it reports already). */
    detached(): DetachedMedia[] {
      return tracked
        .filter((element) => !isInDocument(element))
        .map((element) => ({
          ...mediaInfo(element),
          id: ids.get(element)!,
          lastPlayedAt: lastPlayedAt.get(element) ?? 0,
        }));
    },
    find(id: number): HTMLMediaElement | undefined {
      return tracked.find((element) => ids.get(element) === id);
    },
  };
}

// --- Answering content.ts ---

const snapshot = (): HookSnapshot => ({
  metadata: readMetadata(session?.metadata),
  playbackState: session?.playbackState ?? "none",
  actions: mediaSession ? [...mediaSession.handlers.keys()] : [],
  positionState: mediaSession?.positionState() ?? null,
  detachedMedia: played?.detached() ?? [],
});

window.addEventListener("message", (event: MessageEvent) => {
  if (event.source !== window || !isTagged(event.data) || event.data.dir !== "toHook") return;
  const request = event.data as ToHook;
  switch (request.type) {
    case "snapshot":
      post({ tag: HOOK_TAG, dir: "fromHook", id: request.id, type: "snapshot", snapshot: snapshot() });
      return;
    case "invoke":
      invokeHandler(request);
      return;
    case "media":
      void runOnMedia(request).then((error) =>
        post({
          tag: HOOK_TAG,
          dir: "fromHook",
          id: request.id,
          type: "invoked",
          invoked: error === undefined,
          ...(error === undefined ? {} : { error }),
        }),
      );
      return;
  }
});

function invokeHandler(request: Extract<ToHook, { type: "invoke" }>) {
  const handler = mediaSession?.handlers.get(request.action);
  if (!handler) {
    post({ tag: HOOK_TAG, dir: "fromHook", id: request.id, type: "invoked", invoked: false, error: "no handler" });
    return;
  }
  try {
    // The details a handler gets from Chrome's own media controls.
    const details: MediaSessionActionDetails = { action: request.action };
    if (request.action === "seekto") details.seekTime = request.seekTime;
    handler.call(session, details);
    post({ tag: HOOK_TAG, dir: "fromHook", id: request.id, type: "invoked", invoked: true });
  } catch (error) {
    post({ tag: HOOK_TAG, dir: "fromHook", id: request.id, type: "invoked", invoked: false, error: String(error) });
  }
}

/** Plays, pauses or seeks one of the hook's elements; the error, or undefined when done. */
async function runOnMedia(request: { mediaId: number; action: MediaAction; seekTime?: number }) {
  const element = played?.find(request.mediaId);
  if (!element) return "media element gone";
  try {
    switch (request.action) {
      case "play":
        // Can be refused (NotAllowedError) when the page never had a user gesture.
        await element.play();
        break;
      case "pause":
        element.pause();
        break;
      case "seek":
        element.currentTime = request.seekTime ?? 0;
        break;
    }
    return undefined;
  } catch (error) {
    return String(error);
  }
}

function post(message: FromHook) {
  // "*": the message stays in this window (it's posted to itself); a sandboxed frame's origin is "null", which
  // can't be named as a target.
  window.postMessage(message, "*");
}
