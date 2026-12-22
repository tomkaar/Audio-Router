// Builds the extension into dist/ (load that folder in chrome://extensions ▸ Load unpacked).
//
//   node build.ts           build once
//   node build.ts --watch   rebuild on change (then press ↻ on the extension in chrome://extensions)
//
// Why one Vite build per script, not one build with three entries: each script must come out as one
// self-contained classic script (IIFE), because Chrome loads content scripts as plain scripts, not ES modules.
// A build with several entries would share code through import chunks, which an IIFE can't do. And page-hook.js
// must run synchronously at document_start, before the page's own scripts, so no loader that imports it later.

import { rm } from "node:fs/promises";
import { build } from "vite";

const entries = ["background", "content", "page-hook"] as const;
const watch = process.argv.includes("--watch");

await rm("dist", { recursive: true, force: true });

for (const [index, name] of entries.entries()) {
  await build({
    configFile: false,
    logLevel: "warn",
    // public/ holds manifest.json; copied once, by the first build.
    publicDir: index === 0 ? "public" : false,
    build: {
      outDir: "dist",
      emptyOutDir: false,
      target: "chrome111", // the manifest's minimum_chrome_version (first with "world": "MAIN")
      minify: false, // readable in DevTools while it's a spike
      sourcemap: true,
      modulePreload: false,
      copyPublicDir: index === 0,
      watch: watch ? {} : null,
      rolldownOptions: {
        input: `src/${name}.ts`,
        output: { format: "iife", entryFileNames: `${name}.js` },
      },
    },
  });
}

console.log(watch ? "Watching src/ (dist/ rebuilds on change)…" : "Built dist/");
