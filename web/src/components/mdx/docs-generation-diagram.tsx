import {
  ArrowDown,
  Bot,
  Braces,
  FileCode,
  FileJson,
  FileText,
  Globe,
  Terminal,
} from "lucide-react"
import type { LucideIcon } from "lucide-react"
import type { ReactNode } from "react"

import { cn } from "@/lib/utils"

function Tile({
  icon: Icon,
  title,
  subtitle,
  className,
}: {
  icon: LucideIcon
  title: string
  subtitle?: ReactNode
  className?: string
}) {
  return (
    <div
      className={cn(
        "flex flex-col items-center justify-center rounded-lg border border-fd-border bg-fd-card px-4 py-5 text-center",
        className
      )}
    >
      <Icon className="size-5 text-fd-muted-foreground" aria-hidden />
      <div className="mt-2 text-sm font-medium text-fd-foreground">{title}</div>
      {subtitle ? (
        <div className="mt-1 text-xs text-fd-muted-foreground">{subtitle}</div>
      ) : null}
    </div>
  )
}

function DownArrow({ label }: { label?: ReactNode }) {
  return (
    <div className="flex items-center justify-center gap-2 py-2 text-fd-muted-foreground">
      <ArrowDown className="size-4" aria-hidden />
      {label ? <span className="text-xs">{label}</span> : null}
    </div>
  )
}

/**
 * How the CLI, API, and MCP reference pages are generated: from source to snapshot
 * to the MDX components that render them. Used on the Documentation page.
 */
export function DocsGenerationDiagram() {
  return (
    <figure className="my-8 rounded-xl border border-fd-border bg-fd-muted/30 p-4 sm:p-6">
      <div className="mx-auto max-w-3xl">
        {/* Sources in the Swift project and the hand-edited OpenAPI file. */}
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <Tile
            icon={Terminal}
            title="arlowe CLI"
            subtitle="ArgumentParser commands (Swift)"
          />
          <Tile
            icon={Braces}
            title="openapi.yaml"
            subtitle="hand-edited"
          />
          <Tile
            icon={Bot}
            title="MCP tools"
            subtitle="Swift MCP SDK (Swift)"
          />
        </div>

        <div className="hidden grid-cols-3 gap-3 sm:grid">
          <DownArrow label="pnpm run cli:snapshot" />
          <DownArrow label="(no step — same file)" />
          <DownArrow label="pnpm run mcp:snapshot" />
        </div>
        <div className="sm:hidden">
          <DownArrow />
        </div>

        {/* Committed snapshots in the repo. */}
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <Tile
            icon={FileJson}
            title="arlowe-help.json"
            subtitle="dump of --experimental-dump-help"
          />
          <Tile
            icon={FileCode}
            title="openapi.yaml"
            subtitle="read live by the API pages"
          />
          <Tile
            icon={FileJson}
            title="arlowe-mcp-tools.json"
            subtitle="dump of arlowe mcp dump-tools"
          />
        </div>

        <DownArrow />

        <Tile
          icon={FileText}
          title="Fumadocs build"
          subtitle="MDX pages under content/docs/{cli, api, mcp}"
        />

        <DownArrow />

        {/* MDX components that each page uses to render the snapshots. */}
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <Tile
            icon={Terminal}
            title="<CliCommand>"
            subtitle="cli/*.mdx"
          />
          <Tile
            icon={Braces}
            title="API reference"
            subtitle="api/* (fumadocs-openapi)"
          />
          <Tile
            icon={Globe}
            title="<MCPTool>"
            subtitle="mcp/tools/*.mdx"
          />
        </div>
      </div>
    </figure>
  )
}
