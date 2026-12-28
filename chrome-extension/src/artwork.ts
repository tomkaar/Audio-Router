import type { TabSession } from "./session.ts";

// Match the native host's download limit. The host can resize the image for the local API.
const MAX_IMAGE_BYTES = 256 * 1024;
export const MAX_ARTWORK_DATA_LENGTH = Math.ceil(MAX_IMAGE_BYTES / 3) * 4;
// AVIF: YouTube sends it for some covers whatever the request accepts.
const IMAGE_TYPES = new Set(["image/avif", "image/jpeg", "image/png", "image/webp"]);

/** Try suitably sized covers first. A blocked or oversized source can have a usable alternate. */
export function artworkSources(artwork: TabSession["artwork"]): string[] {
  const https = artwork.slice(0, 4).filter(({ src }) => {
    if (src.length > 2048) return false;
    try {
      return new URL(src).protocol === "https:";
    } catch {
      return false;
    }
  });
  const size = (hint?: string | null) => {
    const side = hint?.match(/^(\d+)x(\d+)$/i);
    return side ? Math.abs(Math.max(Number(side[1]), Number(side[2])) - 192) : Infinity;
  };
  return [...new Set(https.sort((a, b) => size(a.sizes) - size(b.sizes)).map(({ src }) => src))];
}

/** Runs only in the tab's content script. Chrome applies the page's network and cross-origin policies. */
export async function fetchArtwork(sources: readonly string[], signal: AbortSignal): Promise<string | null> {
  for (const src of sources) {
    if (signal.aborted) break;
    try {
      const response = await fetch(src, {
        signal,
        mode: "cors",
        // A page image can be cached without the CORS headers needed to read its bytes.
        cache: "no-store",
        credentials: "omit",
        referrerPolicy: "no-referrer",
        redirect: "error",
      });
      if (!response.body) continue;
      const reader = response.body.getReader();
      try {
        const type = response.headers.get("content-type")?.split(";", 1)[0].trim().toLowerCase();
        if (
          !response.ok ||
          !type ||
          !IMAGE_TYPES.has(type) ||
          Number(response.headers.get("content-length")) > MAX_IMAGE_BYTES
        )
          continue;
        const bytes = new Uint8Array(MAX_IMAGE_BYTES);
        let length = 0;
        while (true) {
          const { done, value } = await reader.read();
          if (done) {
            if (length > 0) {
              let binary = "";
              for (let offset = 0; offset < length; offset += 8192) {
                binary += String.fromCharCode(...bytes.subarray(offset, Math.min(offset + 8192, length)));
              }
              return btoa(binary);
            }
            break;
          }
          if (value.byteLength > MAX_IMAGE_BYTES - length) break;
          bytes.set(value, length);
          length += value.byteLength;
        }
      } finally {
        void reader.cancel().catch(() => {});
        reader.releaseLock();
      }
    } catch {
      // The page cannot read this candidate, or the request timed out.
    }
  }
  return null;
}
