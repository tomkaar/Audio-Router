// Reads web/arlowe-help.json (snapshotted from `arlowe --experimental-dump-help` by
// scripts/gen-cli-help.mjs) and resolves a command path to its node, for <CliCommand>.
import helpJson from "../../arlowe-help.json"

export type HelpNameKind = "long" | "short" | "longWithSingleDash"

export type HelpName = { kind: HelpNameKind; name: string }

export type HelpArgument = {
  kind: "positional" | "flag" | "option"
  abstract?: string
  isOptional: boolean
  isRepeating: boolean
  valueName?: string
  names?: HelpName[]
  preferredName?: HelpName
  shouldDisplay: boolean
  allValues?: string[]
}

export type HelpCommand = {
  commandName: string
  abstract?: string
  discussion?: string
  arguments?: HelpArgument[]
  subcommands?: HelpCommand[]
  superCommands?: string[]
  shouldDisplay?: boolean
}

const root = (helpJson as { command: HelpCommand }).command

// Every name --help, --version (and -h) carries on every subcommand; filter them out
// so each command's Options block shows only the flags it actually introduces.
const rootOptionNames = new Set<string>()
for (const arg of root.arguments ?? []) {
  if (arg.kind === "positional") continue
  for (const name of arg.names ?? []) rootOptionNames.add(nameKey(name))
}

function nameKey(n: HelpName): string {
  return (n.kind === "short" ? "-" : "--") + n.name
}

/** Resolve a space-separated command path, e.g. `"inputs default"`. */
export function resolveCommand(path: string): HelpCommand | undefined {
  const parts = path.trim().split(/\s+/).filter(Boolean)
  let node: HelpCommand = root
  for (const part of parts) {
    const next = (node.subcommands ?? []).find((s) => s.commandName === part)
    if (!next) return undefined
    node = next
  }
  return node
}

export function positionalArgs(node: HelpCommand): HelpArgument[] {
  return (node.arguments ?? []).filter(
    (a) => a.kind === "positional" && a.shouldDisplay !== false,
  )
}

export function commandOptions(node: HelpCommand): HelpArgument[] {
  return (node.arguments ?? []).filter((a) => {
    if (a.kind === "positional") return false
    if (a.shouldDisplay === false) return false
    const names = (a.names ?? []).map(nameKey)
    if (names.length === 0) return false
    return !names.every((n) => rootOptionNames.has(n))
  })
}

/** The leaf verb, e.g. `default` for `arlowe inputs default`. */
export function leafVerb(node: HelpCommand): string {
  return node.commandName
}

/** The prefix path, e.g. `arlowe inputs` for `arlowe inputs default`. */
export function commandPrefix(node: HelpCommand): string {
  return (node.superCommands ?? ["arlowe"]).join(" ")
}

/** The trailing positional signature for the chip, e.g. `<input>` or `<device> <0–100>`. */
export function positionalSignature(node: HelpCommand): string {
  return positionalArgs(node)
    .map((a) => {
      const label = a.valueName ?? "value"
      const open = a.isOptional ? "[" : "<"
      const close = a.isOptional ? "]" : ">"
      const repeat = a.isRepeating ? " ..." : ""
      return `${open}${label}${repeat}${close}`
    })
    .join(" ")
}

/** All long names on an option joined like `--add, -a`. */
export function optionDisplayName(arg: HelpArgument): string {
  const names = arg.names ?? (arg.preferredName ? [arg.preferredName] : [])
  // Longs first, then shorts; drop longWithSingleDash (uncommon, not used here).
  const longs = names.filter((n) => n.kind === "long").map((n) => `--${n.name}`)
  const shorts = names.filter((n) => n.kind === "short").map((n) => `-${n.name}`)
  return [...longs, ...shorts].join(", ")
}
