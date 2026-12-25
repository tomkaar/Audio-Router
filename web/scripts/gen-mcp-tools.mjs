// Freezes `arlowe mcp dump-tools` into web/arlowe-mcp-tools.json, the source the MCP tool
// docs' <MCPTool> component reads at build time.
//
//   npm run mcp:snapshot
//   ARLOWE_BIN=/path/to/dev/arlowe-cli npm run mcp:snapshot
//
// Run it after any change to the MCP tool set (new tool, renamed argument, tightened schema,
// changed annotations) and commit the file with that change so the docs stay aligned with the
// shipped MCP server. ARLOWE_BIN picks a non-installed CLI during active development — handy
// when the Helper in /Applications hasn't been reinstalled yet.
import { execFileSync } from "node:child_process"
import { writeFileSync } from "node:fs"
import { fileURLToPath } from "node:url"

const root = fileURLToPath(new URL("..", import.meta.url))
const target = `${root}arlowe-mcp-tools.json`
const bin = process.env.ARLOWE_BIN || "arlowe"

let raw
try {
  raw = execFileSync(bin, ["mcp", "dump-tools"], { encoding: "utf8" })
} catch (error) {
  console.error(`Couldn't run \`${bin} mcp dump-tools\`.`)
  console.error("Install the command line tool from the panel: ⋯ ▸ Install Command Line Tool…")
  console.error("Or point ARLOWE_BIN at a built arlowe-cli, e.g.")
  console.error("  ARLOWE_BIN=Arlowe/build/.../Release/arlowe-cli npm run mcp:snapshot")
  console.error(error.message)
  process.exit(1)
}

// Parse and re-stringify so the file has a consistent shape and a trailing newline.
const parsed = JSON.parse(raw)
writeFileSync(target, JSON.stringify(parsed, null, 2) + "\n")
console.log(`Wrote ${target.replace(root, "")}.`)
