// Reading a <video>/<audio> element, the same way in both worlds: content.ts reads the elements it can see,
// page-hook.ts the ones only the page's world can reach (13.3). Touches the DOM, so not in session.ts.

import type { MediaInfo } from "./session.ts";

/** Media events that can change a session. Not timeupdate (steady playback is predicted, not sent). */
export const MEDIA_EVENTS = [
  "play",
  "playing",
  "pause",
  "seeked",
  "loadedmetadata",
  "durationchange",
  "emptied",
  "ended",
  "ratechange",
  "volumechange",
] as const;

/**
 * Whether content.ts can see `element` itself: it's in the document's own tree. Its events then reach the
 * document's capture listeners, and querySelectorAll finds it. The others are page-hook.ts's: removed from the page
 * or never added (Spotify Web plays from `new Audio()`), or inside a shadow root (events don't leave it).
 */
export function isInDocument(element: HTMLMediaElement): boolean {
  return element.isConnected && element.getRootNode() === document;
}

export function mediaInfo(element: HTMLMediaElement): MediaInfo {
  return {
    kind: element instanceof HTMLVideoElement ? "video" : "audio",
    paused: element.paused,
    ended: element.ended,
    muted: element.muted || element.volume === 0,
    currentTime: element.currentTime,
    duration: element.duration,
    playbackRate: element.playbackRate,
    audioBytes:
      (element as HTMLMediaElement & { webkitAudioDecodedByteCount?: number }).webkitAudioDecodedByteCount ?? null,
    seekable:
      element.seekable.length > 0
        ? {
            start: element.seekable.start(element.seekable.length - 1),
            end: element.seekable.end(element.seekable.length - 1),
          }
        : null,
  };
}
