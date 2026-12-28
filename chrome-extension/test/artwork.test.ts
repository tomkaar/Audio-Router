import assert from "node:assert/strict";
import { test } from "node:test";
import { artworkSources, fetchArtwork } from "../src/artwork.ts";

test("artworkSources picks suitable HTTPS covers from the tab's metadata", () => {
  assert.deepEqual(
    artworkSources([
      { src: "https://example.com/large.png", sizes: "512x512" },
      { src: "https://example.com/small.png", sizes: "192x192" },
      { src: "http://example.com/cover.jpg", sizes: "192x192" },
      { src: "https://example.com/small.png", sizes: "128x128" },
    ]),
    ["https://example.com/small.png", "https://example.com/large.png"],
  );
});

test("fetchArtwork respects browser request policies and skips a blocked candidate", async (t) => {
  const fetch = t.mock.method(globalThis, "fetch", async (src: RequestInfo | URL, _options?: RequestInit) => {
    if (String(src).endsWith("blocked.png")) throw new TypeError("Image is unavailable");
    return new Response(new Uint8Array([5, 6, 7]), { headers: { "content-type": "image/png" } });
  });
  const signal = new AbortController().signal;
  assert.equal(
    await fetchArtwork(["https://example.com/blocked.png", "https://example.com/cover.png"], signal),
    "BQYH",
  );
  assert.equal(fetch.mock.callCount(), 2);
  assert.deepEqual(fetch.mock.calls[0].arguments[1], {
    signal,
    mode: "cors",
    cache: "no-store",
    credentials: "omit",
    referrerPolicy: "no-referrer",
    redirect: "error",
  });
});

test("fetchArtwork stops reading when the streamed image exceeds the byte limit", async (t) => {
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(new Uint8Array(256 * 1024));
      controller.enqueue(new Uint8Array(1));
    },
    cancel() {
      cancelled = true;
    },
  });
  t.mock.method(globalThis, "fetch", async () => new Response(body, { headers: { "content-type": "image/png" } }));
  assert.equal(await fetchArtwork(["https://example.com/cover.png"], new AbortController().signal), null);
  assert.equal(cancelled, true);
});

test("fetchArtwork can send an image larger than the local API limit to the native host", async (t) => {
  const image = new Uint8Array(106 * 1024).fill(127);
  t.mock.method(globalThis, "fetch", async () => new Response(image, { headers: { "content-type": "image/jpeg" } }));
  const result = await fetchArtwork(["https://example.com/cover.jpg"], new AbortController().signal);
  assert.equal(result, Buffer.from(image).toString("base64"));
});

test("fetchArtwork takes AVIF, which YouTube sends for some covers", async (t) => {
  t.mock.method(
    globalThis,
    "fetch",
    async () => new Response(new Uint8Array([5, 6, 7]), { headers: { "content-type": "image/avif" } }),
  );
  assert.equal(await fetchArtwork(["https://example.com/cover.jpg"], new AbortController().signal), "BQYH");
});
