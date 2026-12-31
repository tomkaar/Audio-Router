// Lays out one MCP tool's docs the way <CliCommand> lays out a CLI subcommand: a tier chip plus
// annotation chips, author prose, a Parameters block pulled from the tool's JSON Schema, then an
// Example Invocation card. Visuals copied from fumadocs-openapi's EndpointBar and <CliCommand>'s
// parameter rows so the three reference sections (API / CLI / MCP) read as one.
import { Children, isValidElement, type ReactNode } from "react"
import { Tab, Tabs } from "fumadocs-ui/components/tabs"
import {
  annotationChips,
  parameters,
  resolveTool,
  typeLabel,
  type MCPToolEntry,
  type MCPToolParameter,
} from "@/lib/mcp-tools"

type MCPToolProps = {
  /** The tool's wire name, e.g. `"set_application_volume"`. */
  name: string
  children?: ReactNode
}

type ExampleProps = {
  /** Which form this example is: default, success, error, etc. Shown as the tab label. */
  variant?: string
  /** A longer label for the tab, if the slug is too terse. */
  label?: string
  children?: ReactNode
}

// Identity components; <MCPTool> sees them as slots. Use one for a single example, or several of
// the same slot with different `variant` for tabs.
export function ExampleInvocation({ children }: ExampleProps) {
  return <>{children}</>
}
ExampleInvocation.displayName = "ExampleInvocation"

function isSlot(node: ReactNode, name: string) {
  if (!isValidElement(node)) return false
  const type = node.type as { displayName?: string } | string
  return typeof type !== "string" && type.displayName === name
}

function anchorFor(name: string): string {
  return "tool-" + name
}

export function MCPTool({ name, children }: MCPToolProps) {
  const entry = resolveTool(name)
  if (!entry) {
    throw new Error(
      `<MCPTool name="${name}"> not found in arlowe-mcp-tools.json. ` +
        `Run \`pnpm run mcp:snapshot\` if the tool was added or renamed.`,
    )
  }

  const params = parameters(entry)

  type Variant = { variant: string; label: string; content: ReactNode }
  const prose: ReactNode[] = []
  const examples: Variant[] = []

  Children.forEach(children, (child, idx) => {
    if (isSlot(child, "ExampleInvocation")) {
      const el = child as React.ReactElement<ExampleProps>
      const variant = el.props.variant ?? "default"
      examples.push({
        variant,
        label: el.props.label ?? defaultVariantLabel(variant),
        content: el.props.children,
      })
      return
    }
    prose.push(<SlotFragment key={idx}>{child}</SlotFragment>)
  })

  const id = anchorFor(name)

  return (
    <div className="mt-6">
      {prose.length > 0 && <div className="mcp-prose">{prose}</div>}

      <ToolChip entry={entry} />

      {params.length > 0 && (
        <ParameterSection anchor={`${id}--parameters`} params={params} />
      )}

      {examples.length > 0 && (
        <ExampleCard title="Example Invocation" anchor={`${id}--invocation`}>
          <VariantContent variants={examples} />
        </ExampleCard>
      )}
    </div>
  )
}

function VariantContent({
  variants,
}: {
  variants: Array<{ variant: string; label: string; content: ReactNode }>
}) {
  if (variants.length === 1) return <>{variants[0]!.content}</>
  return (
    <Tabs items={variants.map((v) => v.label)}>
      {variants.map((v) => (
        <Tab key={v.variant} value={v.label}>
          {v.content}
        </Tab>
      ))}
    </Tabs>
  )
}

function SlotFragment({ children }: { children: ReactNode }) {
  return <>{children}</>
}

function defaultVariantLabel(variant: string): string {
  switch (variant) {
    case "default":
      return "JSON"
    case "success":
      return "Success"
    case "error":
      return "Error"
    default:
      return variant
  }
}

// Tier + annotation chips. The tier (observe/adjust/route/always) is the primary badge,
// matching the HTTP-method / verb chip on the API and CLI reference pages.
function ToolChip({ entry }: { entry: MCPToolEntry }) {
  const tierLabel = entry.tier === "always" ? "Always" : entry.tier
  const chips = annotationChips(entry)
  return (
    <div className="not-prose flex min-h-11 flex-wrap items-center gap-2 rounded-xl border bg-fd-card p-1.5 ps-3.5 text-sm text-fd-card-foreground mb-6">
      <span className="rounded-md bg-fd-primary/10 px-1.5 py-0.5 text-xs font-medium uppercase tracking-wide text-fd-primary">
        {tierLabel}
      </span>
      <code className="font-mono text-[0.8125rem] text-fd-foreground">{entry.name}</code>
      {chips.map((label) => (
        <span
          key={label}
          className="rounded-md bg-fd-muted px-1.5 py-0.5 text-xs text-fd-muted-foreground"
        >
          {label}
        </span>
      ))}
    </div>
  )
}

function ParameterSection({
  anchor,
  params,
}: {
  anchor: string
  params: MCPToolParameter[]
}) {
  return (
    <div className="mt-8">
      <div className="flex flex-wrap items-center gap-2 mb-2">
        <h3 id={anchor} className="scroll-m-28 my-0!">
          <a href={`#${anchor}`} data-card="">
            Parameters
          </a>
        </h3>
      </div>
      <div className="rounded-lg border bg-fd-card px-3">
        {params.map((p) => (
          <ParameterRow key={p.name} param={p} />
        ))}
      </div>
    </div>
  )
}

function ParameterRow({ param }: { param: MCPToolParameter }) {
  const { name, schema, required } = param
  return (
    <div className="scroll-m-20 border-t py-2.5 first:border-t-0">
      <div className="not-prose flex flex-wrap items-center gap-x-2 gap-y-1">
        <code className="text-[0.8125rem] font-medium">
          <span className="text-fd-primary">{name}</span>
          {required && <span className="text-red-400">*</span>}
        </code>
        <span className="font-mono text-xs text-fd-muted-foreground">{typeLabel(schema)}</span>
      </div>
      {schema.description && (
        <p className="text-sm text-fd-muted-foreground mt-1 mb-0">{schema.description}</p>
      )}
      {schema.enum && schema.enum.length > 0 && (
        <p className="text-xs text-fd-muted-foreground mt-1 mb-0">
          Value in{" "}
          {schema.enum.map((v, i) => (
            <span key={String(v)}>
              {i > 0 && " "}
              <code className="font-mono">&quot;{String(v)}&quot;</code>
            </span>
          ))}
        </p>
      )}
    </div>
  )
}

function ExampleCard({
  title,
  anchor,
  children,
}: {
  title: string
  anchor: string
  children: ReactNode
}) {
  return (
    <div className="mt-8 mcp-example">
      <div className="flex flex-wrap items-center gap-2 mb-2">
        <h3 id={anchor} className="scroll-m-28 my-0! text-sm! font-medium!">
          <a href={`#${anchor}`} data-card="">
            {title}
          </a>
        </h3>
      </div>
      {children}
    </div>
  )
}
