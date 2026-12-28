// The messages between the extension's three parts. Types only, plus the hook's tag.
//
//   page-hook.ts (page's world)  ⇄ window.postMessage ⇄  content.ts (isolated world)  ⇄ chrome.runtime ⇄  background.ts
//
// page-hook.ts and content.ts share the page's window but not their JavaScript objects, so they talk through
// window.postMessage. Every message on that channel carries HOOK_TAG and a direction; both sides (and the page)
// receive every window message, so each side ignores anything that isn't tagged and meant for it.

import type { HookSnapshot, TabSession } from "./session.ts";
import type { WireSession } from "./tabs.ts";

export const HOOK_TAG = "arlowe-audio-router:page-hook";

/** Media Session actions the content script asks the hook to run. */
export type HookAction = "play" | "pause" | "previoustrack" | "nexttrack" | "seekto";

/** What the content script asks the hook to do to one of its media elements (`HookSnapshot.detachedMedia`). */
export type MediaAction = "play" | "pause" | "seek";

export type ToHook =
  | { tag: typeof HOOK_TAG; dir: "toHook"; id: number; type: "snapshot" }
  | { tag: typeof HOOK_TAG; dir: "toHook"; id: number; type: "invoke"; action: HookAction; seekTime?: number }
  | {
      tag: typeof HOOK_TAG;
      dir: "toHook";
      id: number;
      type: "media";
      mediaId: number;
      action: MediaAction;
      /** Seconds, for "seek". */
      seekTime?: number;
    };

export type FromHook =
  | { tag: typeof HOOK_TAG; dir: "fromHook"; id: number; type: "snapshot"; snapshot: HookSnapshot }
  | { tag: typeof HOOK_TAG; dir: "fromHook"; id: number; type: "invoked"; invoked: boolean; error?: string }
  /** Sent unasked when the page changes its Media Session (metadata, playbackState, position, handlers). */
  | { tag: typeof HOOK_TAG; dir: "fromHook"; type: "changed" };

/** Content script → service worker: this frame's session changed (null: it stopped playing anything). */
export interface SessionMessage {
  type: "session";
  session: TabSession | null;
}

export type Command = "playPause" | "previous" | "next" | "seek";
/** How a command is carried out: the media element, the page's own Media Session handler, or auto (handler if the
 * page registered one, else the element). Choosable in the spike, to compare the two per site. */
export type Via = "auto" | "element" | "handler";

/** Service worker → content script. */
export interface CommandMessage {
  type: "command";
  command: Command;
  /** Seconds, for "seek". */
  position?: number;
  via?: Via;
}

export interface CommandResult {
  ok: boolean;
  via?: "element" | "handler";
  error?: string;
}

/** Service worker → the selected frame. The frame uses its own advertised artwork. */
export interface ArtworkRequest {
  type: "artwork-request";
  sources: string[];
}

export function isTagged(data: unknown): data is { tag: typeof HOOK_TAG; dir: string } {
  return typeof data === "object" && data !== null && (data as { tag?: unknown }).tag === HOOK_TAG;
}

// --- Service worker ⇄ Arlowe Audio Router's native messaging host (Main.swift / NativeHost.swift in the app) ---

/** The host's name: Chrome finds it through the host manifest Arlowe Audio Router writes (BrowserHostManifest.swift). */
export const HOST_NAME = "com.tommyk.arloweaudiorouter";

export type ToHost =
  | { type: "hello" }
  | { type: "sessions"; sessions: WireSession[] }
  | { type: "artwork"; requestId: string; data: string | null };

export type FromHost =
  | {
      type: "hello";
      app: string;
      version: string;
      /** The browser that started the host (its parent process); empty when unknown. */
      browser: { bundleID?: string; name?: string };
    }
  /** Whether the host reaches the running Arlowe Audio Router; sent when it changes. */
  | { type: "status"; connected: boolean }
  /** From Arlowe Audio Router, for one tab (its menu bar panel, or `POST /v1/browsers/{id}/commands`). */
  | { type: "command"; tabId: number; command: Command | "focus"; position?: number }
  | { type: "artwork-request"; tabId: number; requestId: string };

/** Service worker → content script: send your session again even if unchanged (the service worker restarted and
 * lost what it had). */
export interface ResendMessage {
  type: "resend";
}
