// Lays out one CLI subcommand's docs the way fumadocs-openapi lays out an API operation:
// a title, author prose, a method-style chip, Arguments / Options blocks pulled from
// arlowe-help.json, then Example Request and Example Response cards. Visuals copied from
// fumadocs-openapi's EndpointBar and the API page's parameter rows so the two sides look alike.
import { Children, isValidElement, type ReactNode } from "react"
import { Tab, Tabs } from "fumadocs-ui/components/tabs"
import {
  commandOptions,
  commandPrefix,
  leafVerb,
  optionDisplayName,
  positionalArgs,
  positionalSignature,
  resolveCommand,
  type HelpArgument,
} from "@/lib/cli-help"

type CliCommandProps = {
  /** Space-separated path after `arlowe`, e.g. `"inputs default"`. */
  command: string
  children?: ReactNode
}

type ExampleProps = {
  /** Which form this example is: success, error, no-op, --json, etc. Shown as the tab label. */
  variant?: string
  /** A longer label for the tab, if the slug is too terse. */
  label?: string
  children?: ReactNode
}

// Identity components; <CliCommand> sees them as slots and renders them in the right spots.
// Use one for a single example, or several of the same slot with different `variant` for tabs.
export function ExampleRequest({ children }: ExampleProps) {
  return <>{children}</>
}
ExampleRequest.displayName = "ExampleRequest"

export function ExampleResponse({ children }: ExampleProps) {
  return <>{children}</>
}
ExampleResponse.displayName = "ExampleResponse"

function isSlot(node: ReactNode, name: string) {
  if (!isValidElement(node)) return false
  const type = node.type as { displayName?: string } | string
  return typeof type !== "string" && type.displayName === name
}

function anchorFor(command: string): string {
  return "arlowe-" + command.trim().replace(/\s+/g, "-")
}

export function CliCommand({ command, children }: CliCommandProps) {
  const node = resolveCommand(command)
  if (!node) {
    throw new Error(
      `<CliCommand command="${command}"> not found in arlowe-help.json. ` +
        `Run \`pnpm run cli:snapshot\` if the command was added or renamed.`,
    )
  }

  const positional = positionalArgs(node)
  const options = commandOptions(node)

  // Pull slots out of children; everything else is prose that sits above the chip.
  type Variant = { variant: string; label: string; content: ReactNode }
  const prose: ReactNode[] = []
  const exampleRequests: Variant[] = []
  const exampleResponses: Variant[] = []

  Children.forEach(children, (child, idx) => {
    if (isSlot(child, "ExampleRequest")) {
      const el = child as React.ReactElement<ExampleProps>
      const variant = el.props.variant ?? "success"
      exampleRequests.push({
        variant,
        label: el.props.label ?? defaultVariantLabel(variant),
        content: el.props.children,
      })
      return
    }
    if (isSlot(child, "ExampleResponse")) {
      const el = child as React.ReactElement<ExampleProps>
      const variant = el.props.variant ?? "success"
      exampleResponses.push({
        variant,
        label: el.props.label ?? defaultVariantLabel(variant),
        content: el.props.children,
      })
      return
    }
    prose.push(<SlotFragment key={idx}>{child}</SlotFragment>)
  })

  // The ## heading above this component in MDX owns the anchor and feeds the ToC;
  // sub-sections (Arguments, Options, Example Request/Response) hang off that id.
  const id = anchorFor(command)

  return (
    <div className="mt-6">
      {prose.length > 0 && <div className="cli-prose">{prose}</div>}

      <CommandChip node={node} />

      {positional.length > 0 && (
        <ParameterSection title="Arguments" anchor={`${id}--arguments`} args={positional} />
      )}
      {options.length > 0 && (
        <ParameterSection title="Options" anchor={`${id}--options`} args={options} />
      )}

      {exampleRequests.length > 0 && (
        <ExampleCard title="Example Request" anchor={`${id}--request`}>
          <VariantContent variants={exampleRequests} />
        </ExampleCard>
      )}

      {exampleResponses.length > 0 && (
        <ExampleCard title="Example Response" anchor={`${id}--response`}>
          <VariantContent variants={exampleResponses} />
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
    case "success":
      return "Success"
    case "error":
      return "Error"
    case "noop":
      return "No-op"
    case "json":
      return "--json"
    default:
      return variant
  }
}

// Classes copied from fumadocs-openapi's EndpointBar so the chip reads the same:
// a colored badge (the leaf verb, like HTTP method) + the rest of the command in mono.
function CommandChip({ node }: { node: Parameters<typeof positionalArgs>[0] }) {
  const prefix = commandPrefix(node) // e.g. "arlowe inputs"
  const verb = leafVerb(node) // e.g. "default"
  const signature = positionalSignature(node) // e.g. "<input>"
  return (
    <div className="not-prose flex min-h-11 items-center gap-3 rounded-xl border bg-fd-card p-1.5 ps-3.5 text-sm text-fd-card-foreground mb-6">
      <span className="rounded-md bg-fd-primary/10 px-1.5 py-0.5 text-xs font-medium uppercase tracking-wide text-fd-primary">
        {verb}
      </span>
      <div className="flex min-w-0 items-center gap-2 overflow-x-auto font-mono text-[0.8125rem] text-nowrap [scrollbar-width:none]">
        <span className="text-fd-muted-foreground">{prefix}</span>
        {signature && (
          <span className="rounded-md bg-fd-primary/10 px-1 text-fd-primary">{signature}</span>
        )}
      </div>
    </div>
  )
}

function ParameterSection({
  title,
  anchor,
  args,
}: {
  title: string
  anchor: string
  args: HelpArgument[]
}) {
  return (
    <div className="mt-8">
      <div className="flex flex-wrap items-center gap-2 mb-2">
        <h3 id={anchor} className="scroll-m-28 my-0!">
          <a href={`#${anchor}`} data-card="">
            {title}
          </a>
        </h3>
      </div>
      <div className="rounded-lg border bg-fd-card px-3">
        {args.map((arg, i) => (
          <ParameterRow key={i} arg={arg} />
        ))}
      </div>
    </div>
  )
}

function ParameterRow({ arg }: { arg: HelpArgument }) {
  const isPositional = arg.kind === "positional"
  const name = isPositional ? (arg.valueName ?? "value") : optionDisplayName(arg)
  const type = typeLabel(arg)
  return (
    <div className="scroll-m-20 border-t py-2.5 first:border-t-0">
      <div className="not-prose flex flex-wrap items-center gap-x-2 gap-y-1">
        <code className="text-[0.8125rem] font-medium">
          <span className="text-fd-primary">{name}</span>
          {!arg.isOptional && <span className="text-red-400">*</span>}
        </code>
        <span className="font-mono text-xs text-fd-muted-foreground">{type}</span>
      </div>
      {arg.abstract && (
        <p className="text-sm text-fd-muted-foreground mt-1 mb-0">{arg.abstract}</p>
      )}
      {arg.allValues && arg.allValues.length > 0 && (
        <p className="text-xs text-fd-muted-foreground mt-1 mb-0">
          Value in{" "}
          {arg.allValues.map((v, i) => (
            <span key={v}>
              {i > 0 && " "}
              <code className="font-mono">&quot;{v}&quot;</code>
            </span>
          ))}
        </p>
      )}
    </div>
  )
}

function typeLabel(arg: HelpArgument): string {
  if (arg.kind === "flag") return "flag"
  const base = arg.allValues && arg.allValues.length > 0 ? "enum" : "string"
  return arg.isRepeating ? `${base}[]` : base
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
    <div className="mt-8 cli-example">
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
