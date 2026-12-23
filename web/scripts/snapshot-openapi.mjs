// Freezes the socket API's OpenAPI file for an app release, before you run the Release workflow:
//
//   npm run openapi:snapshot v0.5.0
//
// Writes openapi/versions/v0.5.0.yaml: web/openapi.yaml as people download it (response examples
// from the mock, server set to your Mac), so the site keeps offering that release's file after the
// API changes. Commit it with the release. It won't overwrite a snapshot: delete it first to redo it.
import { existsSync, writeFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import { runnerImport } from "vite"

const version = process.argv[2]
if (!/^v\d+\.\d+\.\d+$/.test(version ?? "")) {
  console.error("Usage: npm run openapi:snapshot vMAJOR.MINOR.PATCH (the release's tag, like v0.5.0)")
  process.exit(1)
}

const root = fileURLToPath(new URL("..", import.meta.url))
const target = `${root}openapi/versions/${version}.yaml`
if (existsSync(target)) {
  console.error(`openapi/versions/${version}.yaml exists already. Delete it first to make it again.`)
  process.exit(1)
}

// Through Vite, not plain Node: the module imports openapi.yaml with ?raw and uses the @/ alias.
// No config file: the site's plugins aren't needed for this one module.
const { module } = await runnerImport("/src/lib/openapi-document.ts", {
  root,
  configFile: false,
  logLevel: "error",
  resolve: { tsconfigPaths: true },
})

writeFileSync(target, module.downloadableDocument(version))
console.log(`Wrote openapi/versions/${version}.yaml. Commit it with the release.`)
