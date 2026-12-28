// Runs in every frame, in the extension's isolated world, from document_start.
//
// It watches the frame's <video>/<audio> elements and its Media Session (directly, and through page-hook.ts), builds
// one session (session.ts) whenever something changes, and sends it to the service worker only when it differs from
// the last one sent. Steady playback sends nothing: no timeupdate listener (that fires 4 times a second), the
// receiver predicts the position. It also carries out the service worker's commands.
//
// The elements it can't see itself (not in the document, or in a shadow root: Spotify Web's music) page-hook.ts
// reports in its snapshot, and plays, pauses and seeks on request (13.3).

import { artworkSources, fetchArtwork } from "./artwork.ts";
import {
  HOOK_TAG,
  isTagged,
  type ArtworkRequest,
  type CommandMessage,
  type CommandResult,
  type FromHook,
  type HookAction,
  type MediaAction,
  type ResendMessage,
  type SessionMessage,
  type ToHook,
} from "./messages.ts";
import { isInDocument, MEDIA_EVENTS, mediaInfo } from "./media.ts";
import {
  buildSession,
  pickMedia,
  readMetadata,
  sameSession,
  type HookSnapshot,
  type MediaInfo,
  type TabSession,
} from "./session.ts";

const HOOK_TIMEOUT_MS = 250;
const UPDATE_DELAY_MS = 100;

/** Media elements seen through their events. Some players swap elements; ones no longer in the document are left
 * to page-hook.ts (if the page played them, it reports them). */
const seen = new Set<HTMLMediaElement>();
const lastPlayedAt = new WeakMap<HTMLMediaElement, number>();
let lastSent: TabSession | null = null;
let artworkLoad: AbortController | undefined;

// --- Watching ---

// Media events don't bubble, so listen in the capture phase on the document: it sees every element's events on
// their way down. (Not elements inside a shadow root, nor a `new Audio()` never added to the page: page-hook.ts
// reports those.)
for (const type of MEDIA_EVENTS) {
  document.addEventListener(
    type,
    (event) => {
      const target = event.target;
      if (!(target instanceof HTMLMediaElement)) return;
      seen.add(target);
      if (type === "play" || type === "playing") lastPlayedAt.set(target, Date.now());
      scheduleUpdate();
    },
    true,
  );
}

window.addEventListener("message", (event: MessageEvent) => {
  if (event.source !== window || !isTagged(event.data) || event.data.dir !== "fromHook") return;
  const message = event.data as FromHook;
  if (message.type === "changed") {
    scheduleUpdate();
    return;
  }
  pending.get(message.id)?.(message);
  pending.delete(message.id);
});

// Leaving the page (or going into the back/forward cache): this frame plays nothing any more.
window.addEventListener("pagehide", () => {
  artworkLoad?.abort();
  if (lastSent === null) return;
  lastSent = null;
  void send({ type: "session", session: null });
});

// --- Building and sending ---

let updateTimer: ReturnType<typeof setTimeout> | undefined;
function scheduleUpdate() {
  // Several events arrive together (pause + seeked + …): one update after they settle.
  clearTimeout(updateTimer);
  updateTimer = setTimeout(() => void update(), UPDATE_DELAY_MS);
}

async function update() {
  const hook = await askHook<"snapshot">({ type: "snapshot" });
  const media = currentMedia(hook?.snapshot ?? null);
  const session = buildSession({
    direct: readMetadata(navigator.mediaSession?.metadata),
    hook: hook?.snapshot ?? null,
    media: media?.info ?? null,
    pageTitle: document.title,
    frame: { url: location.href, isTop: window === window.top },
    now: Date.now(),
  });
  if (sameSession(lastSent, session)) return;
  lastSent = session;
  await send({ type: "session", session });
}

async function send(message: SessionMessage) {
  try {
    await chrome.runtime.sendMessage(message);
  } catch {
    // The extension was reloaded or updated: this old content script can't reach it any more. Reload the tab.
  }
}

/** A media element the session can be about: one this script sees (`element`), or one of page-hook.ts's (`hookId`). */
type Media = { info: MediaInfo; lastPlayedAt: number } & ({ element: HTMLMediaElement } | { hookId: number });

/** The element the session is about (`pickMedia`), among this frame's own and the hook's; null for none. */
function currentMedia(hook: HookSnapshot | null): Media | null {
  const elements = new Set<HTMLMediaElement>(seen);
  for (const element of document.querySelectorAll<HTMLMediaElement>("video, audio")) elements.add(element);
  const media: Media[] = [];
  for (const element of elements) {
    // The others are the hook's: counting them here too would list them twice.
    if (isInDocument(element))
      media.push({ element, info: mediaInfo(element), lastPlayedAt: lastPlayedAt.get(element) ?? 0 });
  }
  for (const { id, lastPlayedAt, ...info } of hook?.detachedMedia ?? []) media.push({ hookId: id, info, lastPlayedAt });
  const index = pickMedia(media.map(({ info, lastPlayedAt }) => ({ ...info, lastPlayedAt })));
  return index === -1 ? null : media[index]!;
}

// --- Talking to page-hook.ts ---

type HookAnswer<T extends "snapshot" | "invoked"> = Extract<FromHook, { type: T }>;
let nextId = 1;
const pending = new Map<number, (message: FromHook) => void>();

type HookRequest =
  | { type: "snapshot" }
  | { type: "invoke"; action: HookAction; seekTime?: number }
  | { type: "media"; mediaId: number; action: MediaAction; seekTime?: number };

/** Asks page-hook.ts; null if it doesn't answer in time (not installed in this frame). */
function askHook<T extends "snapshot" | "invoked">(request: HookRequest): Promise<HookAnswer<T> | null> {
  const id = nextId++;
  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      resolve(null);
    }, HOOK_TIMEOUT_MS);
    pending.set(id, (message) => {
      clearTimeout(timer);
      resolve(message as HookAnswer<T>);
    });
    const message: ToHook = { tag: HOOK_TAG, dir: "toHook", id, ...request };
    window.postMessage(message, "*");
  });
}

// --- Commands from the service worker ---

chrome.runtime.onMessage.addListener((message: CommandMessage | ResendMessage | ArtworkRequest, sender, sendResponse) => {
  if (message?.type === "artwork-request") {
    if (sender.id !== chrome.runtime.id || !lastSent || !Array.isArray(message.sources)) return false;
    const sources = artworkSources(lastSent.artwork).filter((src) => message.sources.includes(src));
    if (sources.length === 0) return false;
    artworkLoad?.abort();
    const controller = new AbortController();
    artworkLoad = controller;
    const timeout = setTimeout(() => controller.abort(), 5000);
    void fetchArtwork(sources, controller.signal).then(sendResponse).finally(() => {
      clearTimeout(timeout);
      if (artworkLoad === controller) artworkLoad = undefined;
    });
    return true;
  }
  if (message?.type === "resend") {
    // The service worker restarted: forget what was sent, so the next update sends the session even if unchanged.
    lastSent = null;
    scheduleUpdate();
    return false;
  }
  if (message?.type !== "command") return false;
  void run(message).then(sendResponse);
  return true; // answers later (sendResponse after the promise)
});

async function run(message: CommandMessage): Promise<CommandResult> {
  const via = message.via ?? "auto";
  const hook = await askHook<"snapshot">({ type: "snapshot" });
  const media = currentMedia(hook?.snapshot ?? null);
  const has = (action: HookAction) => hook?.snapshot.actions.includes(action) ?? false;

  const invoke = async (action: HookAction, seekTime?: number): Promise<CommandResult> => {
    const answer = await askHook<"invoked">({ type: "invoke", action, seekTime });
    if (!answer) return { ok: false, via: "handler", error: "page hook didn't answer" };
    return answer.invoked ? { ok: true, via: "handler" } : { ok: false, via: "handler", error: answer.error };
  };
  // Handler when asked for, or when auto and the page has one; else the element.
  const useHandler = (action: HookAction) => via === "handler" || (via === "auto" && has(action));

  let result: CommandResult;
  switch (message.command) {
    case "playPause": {
      const playing = media ? !media.info.paused && !media.info.ended : hook?.snapshot.playbackState === "playing";
      const action: HookAction = playing ? "pause" : "play";
      if (useHandler(action) || !media) result = await invoke(action);
      else result = await onMedia(media, playing ? "pause" : "play");
      break;
    }
    case "previous":
    case "next":
      // Only the page knows its previous/next: there's no element way.
      if (via === "element") result = { ok: false, via: "element", error: "no element way for previous/next" };
      else result = await invoke(message.command === "next" ? "nexttrack" : "previoustrack");
      break;
    case "seek": {
      const position = message.position ?? 0;
      if (useHandler("seekto") || !media) result = await invoke("seekto", position);
      else result = await onMedia(media, "seek", position);
      break;
    }
  }
  scheduleUpdate();
  return result;
}

/** Plays, pauses or seeks the element itself: here, or through page-hook.ts for one only the page's world holds. */
async function onMedia(media: Media, action: MediaAction, position = 0): Promise<CommandResult> {
  if ("hookId" in media) {
    const answer = await askHook<"invoked">({ type: "media", mediaId: media.hookId, action, seekTime: position });
    if (!answer) return { ok: false, via: "element", error: "page hook didn't answer" };
    return answer.invoked ? { ok: true, via: "element" } : { ok: false, via: "element", error: answer.error };
  }
  const { element } = media;
  try {
    if (action === "pause") element.pause();
    else if (action === "seek") element.currentTime = position;
    // Can be refused (NotAllowedError) when the page never had a user gesture: an extension's call isn't one.
    else await element.play();
    return { ok: true, via: "element" };
  } catch (error) {
    return { ok: false, via: "element", error: String(error) };
  }
}

// A video already playing before this script started (rare at document_start, but cheap to check). Last, so every
// `let` above is set up first.
scheduleUpdate();
