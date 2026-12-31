// One MCP tool's reference page — the layout screenshot 2026-12-28:
//
//   [MCP Tool] [Category]
//   Set application volume
//   `set_application_volume`
//   lead paragraph
//   [Write operation] [Idempotent]
//   ────────────────────────────────────
//   Input                    │ JSON-RPC | Tool call tabs
//     arg rows               │ Request  { … }
//   Output                   │ Response ( success | error dropdown )
//     result rows            │          { … }
//   ────────────────────────────────────
//   Errors (accordion)
//   Usage examples
//
// Input/Output read from inputSchema (via `parameters()` in lib/mcp-tools) and from
// `doc.outputSchema` (via `schemaParameters()` below). Request/Response JSON is derived from
// the wire name + `doc.argumentExample` + `doc.outputExample` + `doc.errors[]`. One tool page
// per MDX file; see scripts/gen-mcp-pages.mjs.
"use client"

import { useState, type ReactNode } from "react"
import { Tab, Tabs } from "fumadocs-ui/components/tabs"
import { Accordion, Accordions } from "fumadocs-ui/components/accordion"
import { DynamicCodeBlock } from "fumadocs-ui/components/dynamic-codeblock"
import {
  annotationChips,
  parameters,
  resolveTool,
  typeLabel,
  type JSONSchema,
  type JSONValue,
  type MCPToolDoc,
  type MCPToolEntry,
  type MCPToolErrorDoc,
  type MCPToolParameter,
} from "@/lib/mcp-tools"

type MCPToolPageProps = {
  /** The tool's wire name, e.g. `"set_application_volume"`. */
  name: string
}

export function MCPToolPage({ name }: MCPToolPageProps) {
  const entry = resolveTool(name)
  if (!entry) {
    throw new Error(
      `<MCPToolPage name="${name}"> not found in arlowe-mcp-tools.json. ` +
        `Run \`pnpm run mcp:snapshot\` if the tool was added or renamed.`,
    )
  }
  if (!entry.doc) {
    throw new Error(
      `<MCPToolPage name="${name}"> has no MCPToolDoc in Swift. ` +
        `Add one in Arlowe/MCP/Tools/ and resnapshot.`,
    )
  }

  const doc = entry.doc
  const inputParams = parameters(entry)
  const outputParams = doc.outputSchema ? schemaParameters(doc.outputSchema) : []

  const requestJsonRpc = formatJson({
    jsonrpc: "2.0",
    id: 1,
    method: "tools/call",
    params: {
      name: entry.name,
      arguments: (doc.argumentExample ?? {}) as JSONValue,
    },
  })

  const requestToolCall = formatJson({
    name: entry.name,
    arguments: (doc.argumentExample ?? {}) as JSONValue,
  })

  const responseVariants: ResponseVariant[] = [
    successVariant(doc),
    ...doc.errors.map((e) => errorVariant(e)),
  ]

  return (
    <div className="not-prose space-y-10 min-w-0">
      <PageHeader entry={entry} doc={doc} />

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <div className="space-y-8 min-w-0">
          <Section title="Input" intro="Arguments accepted by this tool.">
            {inputParams.length === 0 ? (
              <EmptyNote>This tool takes no arguments.</EmptyNote>
            ) : (
              <ParamList>
                {inputParams.map((p) => (
                  <ParamRow key={p.name} param={p} example={exampleFor(doc.argumentExample, p.name)} />
                ))}
              </ParamList>
            )}
          </Section>

          <Section title="Output" intro="Structured result returned by the tool.">
            {outputParams.length === 0 ? (
              <EmptyNote>This tool returns only the standard text summary.</EmptyNote>
            ) : (
              <ParamList>
                {outputParams.map((p) => (
                  <ParamRow key={p.name} param={p} example={exampleFor(doc.outputExample, p.name)} />
                ))}
              </ParamList>
            )}
          </Section>
        </div>

        <div className="space-y-6 min-w-0">
          <RequestCard jsonRpc={requestJsonRpc} toolCall={requestToolCall} />
          <ResponseCard variants={responseVariants} />
        </div>
      </div>

      {doc.errors.length > 0 && (
        <Section title="Errors">
          <Accordions>
            {doc.errors.map((e) => (
              <Accordion key={e.code} title={e.title}>
                <p>{e.description}</p>
                <p>
                  Code: <code>{e.code}</code>
                </p>
              </Accordion>
            ))}
          </Accordions>
        </Section>
      )}

      {doc.usageExamples.length > 0 && (
        <Section title="Usage examples">
          <div className="space-y-4">
            {doc.usageExamples.map((ex, i) => (
              <UsageExampleRow key={i} example={ex} />
            ))}
          </div>
        </Section>
      )}
    </div>
  )
}

// --- Subcomponents --------------------------------------------------------

function PageHeader({ entry, doc }: { entry: MCPToolEntry; doc: MCPToolDoc }) {
  const chips = annotationChips(entry)
  return (
    <div className="space-y-3 border-b pb-6">
      <div className="flex flex-wrap items-center gap-2 text-xs font-medium uppercase tracking-wide">
        <span className="rounded-md bg-fd-primary/10 px-1.5 py-0.5 text-fd-primary">MCP Tool</span>
        <span className="text-fd-muted-foreground">{doc.category}</span>
      </div>
      <h1 className="text-3xl font-semibold tracking-tight break-words">{doc.title}</h1>
      <div className="flex flex-wrap items-center gap-3">
        <code className="rounded bg-fd-muted px-1.5 py-0.5 font-mono text-sm break-all">{entry.name}</code>
      </div>
      {entry.description && <p className="text-fd-muted-foreground">{entry.description}</p>}
      {chips.length > 0 && (
        <div className="flex flex-wrap gap-2 text-xs">
          {chips.map((label) => (
            <span
              key={label}
              className="rounded-md border px-2 py-0.5 text-fd-muted-foreground"
            >
              {label}
            </span>
          ))}
          <span className="rounded-md bg-fd-primary/10 px-2 py-0.5 text-fd-primary">
            Tier: {tierLabel(entry.tier)}
          </span>
        </div>
      )}
    </div>
  )
}

function Section({ title, intro, children }: { title: string; intro?: string; children: ReactNode }) {
  return (
    <section className="space-y-3">
      <h2 className="text-lg font-semibold tracking-tight">{title}</h2>
      {intro && <p className="text-sm text-fd-muted-foreground">{intro}</p>}
      {children}
    </section>
  )
}

function EmptyNote({ children }: { children: ReactNode }) {
  return <p className="text-sm italic text-fd-muted-foreground">{children}</p>
}

function ParamList({ children }: { children: ReactNode }) {
  return <div className="rounded-lg border bg-fd-card divide-y">{children}</div>
}

function ParamRow({ param, example }: { param: MCPToolParameter; example?: JSONValue }) {
  const { name, schema, required } = param
  return (
    <div className="px-3 py-2.5">
      <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
        <code className="font-mono text-[0.8125rem] font-medium">
          <span className="text-fd-primary">{name}</span>
        </code>
        <span className="font-mono text-xs text-fd-muted-foreground">{typeLabel(schema)}</span>
        {required && <span className="text-xs font-medium text-red-400">required</span>}
      </div>
      {schema.description && (
        <p className="mt-1 text-sm text-fd-muted-foreground">{schema.description}</p>
      )}
      {schema.enum && schema.enum.length > 0 && (
        <p className="mt-1 text-xs text-fd-muted-foreground">
          Value in{" "}
          {schema.enum.map((v, i) => (
            <span key={String(v)}>
              {i > 0 && " "}
              <code className="font-mono">&quot;{String(v)}&quot;</code>
            </span>
          ))}
        </p>
      )}
      {(schema.minimum !== undefined || schema.maximum !== undefined) && (
        <p className="mt-1 text-xs text-fd-muted-foreground">
          {schema.minimum !== undefined && <>Minimum: {schema.minimum}</>}
          {schema.minimum !== undefined && schema.maximum !== undefined && <> · </>}
          {schema.maximum !== undefined && <>Maximum: {schema.maximum}</>}
        </p>
      )}
      {example !== undefined && (
        <p className="mt-1 font-mono text-xs text-fd-muted-foreground break-all">
          Example: <code>{formatInline(example)}</code>
        </p>
      )}
    </div>
  )
}

function RequestCard({ jsonRpc, toolCall }: { jsonRpc: string; toolCall: string }) {
  return (
    <div className="space-y-2 min-w-0">
      <div className="flex items-center justify-between">
        <h3 className="text-sm font-semibold">Request</h3>
      </div>
      <Tabs items={["JSON-RPC", "Tool call"]}>
        <Tab value="JSON-RPC">
          <div className="min-w-0 overflow-x-auto">
            <DynamicCodeBlock lang="json" code={jsonRpc} />
          </div>
        </Tab>
        <Tab value="Tool call">
          <div className="min-w-0 overflow-x-auto">
            <DynamicCodeBlock lang="json" code={toolCall} />
          </div>
        </Tab>
      </Tabs>
    </div>
  )
}

type ResponseVariant = { label: string; isError: boolean; code: string }

function ResponseCard({ variants }: { variants: ResponseVariant[] }) {
  const [selected, setSelected] = useState(0)
  const current = variants[selected] ?? variants[0]
  if (!current) return null
  return (
    <div className="space-y-2 min-w-0">
      <div className="flex items-center justify-between gap-2">
        <h3 className="text-sm font-semibold">Response</h3>
        {variants.length > 1 && (
          <select
            className="rounded-md border bg-fd-background px-2 py-1 text-xs max-w-[50%] truncate"
            value={selected}
            onChange={(e) => setSelected(Number(e.target.value))}
          >
            {variants.map((v, i) => (
              <option key={v.label} value={i}>
                {v.label}
              </option>
            ))}
          </select>
        )}
      </div>
      <p className="text-xs text-fd-muted-foreground">
        {current.isError ? (
          <span className="text-red-400">isError: true</span>
        ) : (
          <span className="text-green-500">isError: false</span>
        )}
      </p>
      <div className="min-w-0 overflow-x-auto">
        <DynamicCodeBlock lang="json" code={current.code} />
      </div>
    </div>
  )
}

function UsageExampleRow({ example }: { example: { prompt: string; behaviour: string } }) {
  return (
    <div className="rounded-lg border bg-fd-card p-3 space-y-2">
      <div>
        <p className="text-xs font-medium uppercase tracking-wide text-fd-muted-foreground">
          Natural language prompt
        </p>
        <p className="mt-0.5 text-fd-foreground">&ldquo;{example.prompt}&rdquo;</p>
      </div>
      <div>
        <p className="text-xs font-medium uppercase tracking-wide text-fd-muted-foreground">
          Expected behaviour
        </p>
        <p className="mt-0.5 text-sm text-fd-muted-foreground">{example.behaviour}</p>
      </div>
    </div>
  )
}

// --- Helpers --------------------------------------------------------------

function tierLabel(tier: MCPToolEntry["tier"]): string {
  if (tier === "always") return "Always allowed"
  return tier[0]!.toUpperCase() + tier.slice(1)
}

function schemaParameters(schema: JSONSchema): MCPToolParameter[] {
  const props = schema.properties ?? {}
  const required = new Set(schema.required ?? [])
  return Object.entries(props).map(([name, s]) => ({
    name,
    schema: s,
    required: required.has(name),
  }))
}

function exampleFor(payload: JSONValue | null | undefined, name: string): JSONValue | undefined {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return undefined
  const value = (payload as Record<string, JSONValue>)[name]
  return value
}

function formatJson(value: JSONValue): string {
  return JSON.stringify(value, null, 2)
}

function formatInline(value: JSONValue): string {
  if (typeof value === "string") return `"${value}"`
  return JSON.stringify(value)
}

function successVariant(doc: MCPToolDoc): ResponseVariant {
  const summaryText = `(the tool's one-line summary sentence)`
  const body = {
    jsonrpc: "2.0",
    id: 1,
    result: {
      content: [{ type: "text", text: summaryText }],
      structuredContent: (doc.outputExample ?? {}) as JSONValue,
      isError: false,
    },
  }
  return { label: "Success", isError: false, code: formatJson(body) }
}

function errorVariant(err: MCPToolErrorDoc): ResponseVariant {
  const body = {
    jsonrpc: "2.0",
    id: 1,
    result: {
      content: [{ type: "text", text: err.description }],
      structuredContent: {
        error: { code: err.code, message: err.description },
      },
      isError: true,
    },
  }
  return { label: err.title, isError: true, code: formatJson(body) }
}
