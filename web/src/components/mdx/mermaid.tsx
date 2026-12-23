import { useId } from "react"
import { CodeBlock, Pre } from "fumadocs-ui/components/codeblock"
import { register, render } from "pele/core"
import flowchart from "pele/diagrams/flowchart"

// Only flowcharts, so the page's JavaScript carries one diagram type, not all of Pele's.
register(flowchart)

// The wide layout is shown only where the column fits it at 75 % or more: smaller, its
// text gets too small to read, and the narrow (stacked) layout is shown instead.
const MIN_SCALE = 0.75

/**
 * A Mermaid diagram as SVG, drawn by Pele when the page renders (no Mermaid script in the
 * browser). Colors come from the Fumadocs theme (styles.css, .pele), so it follows light
 * and dark mode. In MDX: <Mermaid chart={`flowchart LR ...`} />
 */
export function Mermaid({ chart }: { chart: string }) {
  // A CSS class name for this diagram's two layouts: React's id without its punctuation.
  const id = `mermaid${useId().replace(/[^a-zA-Z0-9]/g, "")}`

  try {
    const wide = render(chart, { idPrefix: id })
    const narrow = render(chart, { idPrefix: `${id}narrow`, maxWidth: 320 })
    if (narrow.width >= wide.width) return <div dangerouslySetInnerHTML={{ __html: wide.svg }} />

    const breakpoint = Math.round(wide.width * MIN_SCALE)
    return (
      <div className="my-6 [container-type:inline-size]">
        <style>{`
          .${id}-wide { display: none }
          @container (min-width: ${breakpoint}px) {
            .${id}-wide { display: block }
            .${id}-narrow { display: none }
          }
        `}</style>
        <div className={`${id}-wide`} dangerouslySetInnerHTML={{ __html: wide.svg }} />
        <div className={`${id}-narrow mx-auto max-w-sm`} dangerouslySetInnerHTML={{ __html: narrow.svg }} />
      </div>
    )
  } catch {
    return (
      <CodeBlock title="Mermaid">
        <Pre>{chart}</Pre>
      </CodeBlock>
    )
  }
}
