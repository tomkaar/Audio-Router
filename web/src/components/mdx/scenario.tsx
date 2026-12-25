import { CodeBlock, Pre } from "fumadocs-ui/components/codeblock"

export type ScenarioCall = {
  name: string
  /** Short clause, "why this tool call" — shown beside the name. */
  why?: string
  /** Shown as a one-line arg summary, e.g. `{ bundleId: "com.spotify.client" }`. */
  args?: string
}

export type ScenarioProps = {
  /** The scenario's own heading. */
  title: string
  /** The user prompt shown in a Fumadocs code block — with copy button — so readers can paste it as-is. */
  prompt: string
  /** The illustrative tool-call sequence. Each call renders name · why · args. */
  calls: ScenarioCall[]
}

/**
 * One "ask your model to do X" example (Phase 16.12):
 *   1. A heading
 *   2. The user's prompt in a copyable code block
 *   3. An illustrative list of tool calls the model is expected to make
 *
 * Every agent is different; the sequence is a sketch, not a guarantee. The outer page carries
 * the big disclaimer; this component only paints the box.
 */
export function Scenario({ title, prompt, calls }: ScenarioProps) {
  return (
    <section className="my-8 rounded-lg border border-fd-border p-5 not-prose">
      <h3 className="text-lg font-semibold mb-3">{title}</h3>
      <p className="text-sm text-fd-muted-foreground mb-2">You type:</p>
      <CodeBlock>
        <Pre className="px-4 py-1">{prompt}</Pre>
      </CodeBlock>
      <p className="text-sm text-fd-muted-foreground mt-4 mb-2">Illustrative tool calls:</p>
      <ol className="space-y-2 pl-6 list-decimal marker:text-fd-muted-foreground">
        {calls.map((call, index) => (
          <li key={index} className="text-sm">
            <code className="rounded bg-fd-muted px-1.5 py-0.5 font-mono text-[0.85em]">{call.name}</code>
            {call.why && <span className="text-fd-muted-foreground"> — {call.why}</span>}
            {call.args && (
              <div className="pl-1 pt-1">
                <code className="rounded bg-fd-muted px-1.5 py-0.5 font-mono text-[0.8em]">{call.args}</code>
              </div>
            )}
          </li>
        ))}
      </ol>
    </section>
  )
}
