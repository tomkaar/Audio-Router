// Reads web/arlowe-mcp-tools.json (snapshotted from `arlowe mcp dump-tools` by
// scripts/gen-mcp-tools.mjs) and resolves a tool name to its entry, for <MCPTool>.
import mcpToolsJson from "../../arlowe-mcp-tools.json"

export type MCPToolTier = "always" | "observe" | "adjust" | "route"

/// The standard MCP `Tool.Annotations` the dump emits (keys match the MCP wire format).
export type MCPToolAnnotations = {
  title?: string
  readOnlyHint?: boolean
  destructiveHint?: boolean
  idempotentHint?: boolean
  openWorldHint?: boolean
}

/// One entry from arlowe-mcp-tools.json — a Tool as the MCP SDK serialises it, plus `tier` and the
/// optional `doc` block (rich metadata authored on the Swift side via `MCPToolDoc`). Tools without
/// a `doc` yet get `doc: null` and the docs site keeps them on the shared tier page.
export type MCPToolEntry = {
  name: string
  tier: MCPToolTier
  description?: string
  inputSchema: JSONSchema
  annotations?: MCPToolAnnotations
  doc: MCPToolDoc | null
}

/// Arbitrary JSON (same shape as MCP's `Value`). Used for example argument/response payloads.
export type JSONValue = string | number | boolean | null | JSONValue[] | { [key: string]: JSONValue }

/// Rich per-tool documentation from Arlowe/MCP/ToolDoc.swift. Fields that may be omitted in the
/// Swift struct are optional here too; `errors` and `usageExamples` default to empty lists.
export type MCPToolDoc = {
  title: string
  category: string
  argumentExample: JSONValue | null
  outputSchema: JSONSchema | null
  outputExample: JSONValue | null
  errors: MCPToolErrorDoc[]
  usageExamples: MCPToolUsageExample[]
}

export type MCPToolErrorDoc = {
  code: string
  title: string
  description: string
}

export type MCPToolUsageExample = {
  prompt: string
  behaviour: string
}

/// A minimal JSON Schema shape — only what the dump emits for arlowe's tools. Extend as needed.
export type JSONSchema = {
  type?: string
  description?: string
  properties?: Record<string, JSONSchema>
  required?: string[]
  additionalProperties?: boolean
  minimum?: number
  maximum?: number
  enum?: unknown[]
  items?: JSONSchema
}

const entries = mcpToolsJson as MCPToolEntry[]

/** Look up one tool entry by name; undefined if not in the snapshot. */
export function resolveTool(name: string): MCPToolEntry | undefined {
  return entries.find((t) => t.name === name)
}

/** Every entry in the snapshot. */
export function allTools(): MCPToolEntry[] {
  return entries
}

/** The properties the tool declares, in schema order, each tagged with its required flag. */
export type MCPToolParameter = {
  name: string
  schema: JSONSchema
  required: boolean
}

export function parameters(entry: MCPToolEntry): MCPToolParameter[] {
  const props = entry.inputSchema.properties ?? {}
  const required = new Set(entry.inputSchema.required ?? [])
  return Object.entries(props).map(([name, schema]) => ({
    name,
    schema,
    required: required.has(name),
  }))
}

/** A short, humanised type label for the Parameters block, e.g. `string`, `number (0–1)`, `boolean`. */
export function typeLabel(schema: JSONSchema): string {
  const base = schema.type ?? "value"
  if (base === "number" || base === "integer") {
    if (schema.minimum !== undefined && schema.maximum !== undefined) {
      return `${base} (${schema.minimum}–${schema.maximum})`
    }
  }
  if (schema.enum && schema.enum.length > 0) return "enum"
  return base
}

/** Chip labels for the MCP annotations the SDK emits. Only hints that are present with true/false. */
export function annotationChips(entry: MCPToolEntry): string[] {
  const a = entry.annotations
  if (!a) return []
  const chips: string[] = []
  if (a.readOnlyHint === true) chips.push("Read-only")
  if (a.idempotentHint === true) chips.push("Idempotent")
  if (a.destructiveHint === true) chips.push("Destructive")
  else if (a.destructiveHint === false) chips.push("Non-destructive")
  if (a.openWorldHint === true) chips.push("Open-world")
  return chips
}
