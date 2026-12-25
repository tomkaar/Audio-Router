// Freezes `arlowe --experimental-dump-help` into web/arlowe-help.json, the source the
// CLI docs' <CliCommand> component reads at build time.
//
//   npm run cli:snapshot
//
// Run it after any change to the CLI's commands, flags, or help text, and commit the file
// with that change so the docs stay aligned with the shipped binary.
import { execFileSync } from "node:child_process"
import { writeFileSync } from "node:fs"
import { fileURLToPath } from "node:url"

const root = fileURLToPath(new URL("..", import.meta.url))
const target = `${root}arlowe-help.json`

let raw
try {
  raw = execFileSync("arlowe", ["--experimental-dump-help"], { encoding: "utf8" })
} catch (error) {
  console.error("Couldn't run `arlowe --experimental-dump-help`.")
  console.error("Install the command line tool from the panel: ⋯ ▸ Install Command Line Tool…")
  console.error(error.message)
  process.exit(1)
}

// Parse and re-stringify so the file has a consistent shape and a trailing newline.
const parsed = JSON.parse(raw)
writeFileSync(target, JSON.stringify(parsed, null, 2) + "\n")
console.log(`Wrote ${target.replace(root, "")}.`)
