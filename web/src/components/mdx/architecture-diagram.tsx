import {
  ArrowDown,
  Bot,
  Command,
  DiscAlbum,
  Globe,
  Headphones,
  Music,
  Network,
  Package,
  Plug,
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
 * The four client surfaces at the top, converging on the socket API and the app,
 * and below it the players the app reads for Currently Playing.
 * Used on the Architecture page in content/docs/architecture.mdx.
 */
export function ArchitectureDiagram() {
  return (
    <figure className="my-8 rounded-xl border border-fd-border bg-fd-muted/30 p-4 sm:p-6">
      <div className="mx-auto max-w-3xl">
        {/* Clients */}
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-4">
          <Tile icon={Terminal} title="Terminal" subtitle="CLI commands" />
          <Tile icon={Bot} title="AI clients" subtitle="MCP · stdio" />
          <Tile icon={Command} title="Raycast" subtitle="Extension" />
          <Tile icon={Globe} title="Browser" subtitle="Extension" />
        </div>

        {/* Transport labels: shown per-column on wide screens, collapsed on narrow. */}
        <div className="hidden grid-cols-4 gap-3 sm:grid">
          <DownArrow />
          <DownArrow />
          <DownArrow label="direct" />
          <DownArrow label="native messaging" />
        </div>
        <div className="sm:hidden">
          <DownArrow />
        </div>

        {/* Middle layer: arlowe-cli fuses Terminal + AI clients; Browser feeds the
            native messaging host, a separate process from the app's binary; Raycast's lane is just a line passing
            through to the API. */}
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-4">
          <Tile
            icon={Package}
            title="arlowe-cli binary"
            subtitle="ArgumentParser · Swift MCP SDK · shared API client"
            className="sm:col-span-2"
          />
          <div
            className="hidden items-center justify-center sm:flex"
            aria-hidden
          >
            <div className="h-full w-px bg-fd-border" />
          </div>
          <Tile
            icon={Plug}
            title="Native messaging host"
            subtitle="Arlowe's binary, started by the browser"
          />
        </div>

        {/* Each of the three talks to the API on its own: one arrow per column. */}
        <div className="hidden grid-cols-4 gap-3 sm:grid">
          <div className="col-span-2">
            <DownArrow />
          </div>
          <DownArrow />
          <DownArrow />
        </div>
        <div className="sm:hidden">
          <DownArrow />
        </div>

        <Tile
          icon={Network}
          title="Arlowe local API"
          subtitle="Unix domain socket · ctl.sock"
        />

        <DownArrow />

        <Tile
          icon={Headphones}
          title="Arlowe.app"
          subtitle="Audio engine · Rules · Permissions · SSE event stream"
        />

        <DownArrow label="only while the panel is open" />

        {/* Not clients: the app asks these what plays, and presses their buttons. */}
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <Tile icon={Music} title="Spotify and Music" subtitle="AppleScript" />
          <Tile
            icon={DiscAlbum}
            title="System players"
            subtitle="MediaRemote bridge · off by default"
          />
        </div>
      </div>
    </figure>
  )
}
