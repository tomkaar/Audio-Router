import {
  EighthNote,
  Globe,
  Headphones,
  Laptop,
  Speaker,
  Video,
} from "lucide-react"
import type { LucideIcon } from "lucide-react"
import type { ComponentProps, ReactNode } from "react"

import { BrushBackdrop } from "@/components/brush-backdrop"
import { Card, CardContent } from "@/components/ui/card"
import { cn } from "@/lib/utils"

type DeviceId = "speakers" | "macbook" | "headphones"

const devices: Array<{ id: DeviceId; name: string; icon: LucideIcon }> = [
  { id: "speakers", name: "Speakers", icon: Speaker },
  { id: "macbook", name: "MacBook Pro Speakers", icon: Laptop },
  { id: "headphones", name: "Headphones", icon: Headphones },
]

// A generic app icon: a rounded tile like a macOS app icon. Kind of app, not
// a real product, so the diagram doesn't use other companies' logos.
function AppTile({
  className,
  children,
}: {
  className: string
  children?: ReactNode
}) {
  return (
    <span
      className={cn(
        "flex size-10 shrink-0 items-center justify-center rounded-[22.5%] shadow-sm sm:size-12",
        className
      )}
    >
      {children}
    </span>
  )
}

// Each app is routed to one device; several apps can share a device. Two
// apps share a name, so each has its own id.
const apps: Array<{
  id: string
  name: string
  tile: ReactNode
  device: DeviceId
}> = [
  {
    id: "music-green",
    name: "Music service",
    // Black with a green disc.
    tile: (
      <AppTile className="bg-neutral-950">
        <span className="size-3/5 rounded-full bg-[#1ED760]" />
      </AppTile>
    ),
    device: "speakers",
  },
  {
    id: "music-note",
    name: "Music service",
    // White with a single near-black note. The ring keeps the white tile
    // visible on the white card.
    tile: (
      <AppTile className="bg-white ring-1 ring-black/10">
        <EighthNote className="size-1/2 text-neutral-800" strokeWidth={2.5} />
      </AppTile>
    ),
    device: "macbook",
  },
  {
    id: "browser",
    name: "Browser",
    tile: (
      <AppTile className="bg-linear-to-br from-sky-400 to-blue-600">
        <Globe className="size-1/2 text-white" strokeWidth={2.25} />
      </AppTile>
    ),
    device: "headphones",
  },
  {
    id: "video-calls",
    name: "Video calls",
    tile: (
      <AppTile className="bg-linear-to-br from-indigo-400 to-violet-600">
        <Video className="size-1/2 text-white" strokeWidth={2.25} />
      </AppTile>
    ),
    device: "headphones",
  },
]

// Both columns spread their rows evenly over the same height (each row is
// flex-1 and centers its content), so row i's center sits at (i + 0.5) / n
// of the height. The SVG uses a 0–100 coordinate space stretched over the
// middle column, so these percentages can be used directly as y values.
const rowCenter = (index: number, count: number) =>
  ((index + 0.5) / count) * 100

function routePath(appIndex: number, deviceIndex: number) {
  const y1 = rowCenter(appIndex, apps.length)
  const y2 = rowCenter(deviceIndex, devices.length)
  // A cubic Bézier: leaves the app horizontally, bends, and arrives at the
  // device horizontally. The control points sit halfway across.
  return `M 0 ${y1} C 50 ${y1}, 50 ${y2}, 100 ${y2}`
}

// One path per app, shared by the line and the dot that travels along it.
const routes = apps.map((app, appIndex) => ({
  app,
  d: routePath(
    appIndex,
    devices.findIndex((d) => d.id === app.device)
  ),
}))

// Each trip: the dot travels for the first 80% of TRIP_SECONDS, then rests
// (hidden) for the rest, so the trips don't run back to back. Routes start
// STAGGER_SECONDS apart so the dots don't move in lockstep.
const TRIP_SECONDS = 3
const STAGGER_SECONDS = 0.7
const PULSE_SECONDS = 1.2

// A "dot" is a zero-length line with a round cap. The SVG is stretched
// (preserveAspectRatio="none"), which would squash a <circle> into an oval,
// but with non-scaling-stroke the cap is drawn in screen pixels, so it stays
// a perfect circle. stroke-width is its diameter in pixels.
function Dot(props: ComponentProps<"path">) {
  return (
    <path
      d="M 0 0 L 0 0"
      fill="none"
      stroke="currentColor"
      strokeLinecap="round"
      vectorEffect="non-scaling-stroke"
      {...props}
    />
  )
}

/**
 * A pulsing dot that travels along `path` from the app to the device, using
 * SVG's built-in animation elements (no JavaScript, no re-renders):
 * - <animateMotion> moves the group along the route
 * - <animate opacity> fades it in at the app and out at the device, and keeps
 *   it hidden before its first start (the group's base opacity is 0)
 * - the halo <animate>s grow and fade a ring around the dot: the pulse
 */
function SignalDot({ path, delay }: { path: string; delay: number }) {
  const begin = `${delay}s`
  return (
    <g opacity={0}>
      <animateMotion
        path={path}
        dur={`${TRIP_SECONDS}s`}
        begin={begin}
        repeatCount="indefinite"
        keyPoints="0;1;1"
        keyTimes="0;0.8;1"
        calcMode="linear"
      />
      <animate
        attributeName="opacity"
        values="0;1;1;0;0"
        keyTimes="0;0.08;0.72;0.8;1"
        dur={`${TRIP_SECONDS}s`}
        begin={begin}
        repeatCount="indefinite"
      />

      {/* Pulse: a halo that grows from the dot's size and fades out. */}
      <Dot strokeWidth={6}>
        <animate
          attributeName="stroke-width"
          values="6;18"
          dur={`${PULSE_SECONDS}s`}
          repeatCount="indefinite"
        />
        <animate
          attributeName="stroke-opacity"
          values="0.5;0"
          dur={`${PULSE_SECONDS}s`}
          repeatCount="indefinite"
        />
      </Dot>
      <Dot strokeWidth={6} />
    </g>
  )
}

export function AudioRouting() {
  return (
    <section id="audio-routing" className="mx-auto max-w-6xl px-6 pt-8 pb-4">
      {/* The whole section sits in one card, so its text uses the card's light
          theme colors (dark text, berry label) instead of the white-on-dark
          colors used directly on the page background. The card is white, so
          it's marked data-header-light: while it is behind the header, the
          header switches to dark text (see useHeaderOnDark in site-header). */}
      <Card data-header-light className="relative py-12 text-center sm:py-16">
        <BrushBackdrop />
        <CardContent className="relative px-6 sm:px-12">
          <p className="text-sm font-medium text-primary">Audio routing</p>

          <h2 className="mt-4 font-heading text-3xl font-semibold tracking-tight sm:text-5xl">
            <span className="block">Different apps.</span>
            <span className="block">Different destinations.</span>
          </h2>

          <p className="mx-auto mt-6 max-w-2xl text-lg text-pretty text-muted-foreground">
            Listen to music through your speakers while keeping your calls in
            your headphones.
          </p>

          <div className="mx-auto mt-12 max-w-3xl">
            {/* Screen readers get the routes as a list; the diagram is visual only. */}
            <ul className="sr-only">
              {apps.map((app) => (
                <li key={app.id}>
                  {app.name} plays through{" "}
                  {devices.find((d) => d.id === app.device)?.name}
                </li>
              ))}
            </ul>

            {/* grid-rows-1 pins the single row to the grid's height. Without it
                the row grows to fit the SVG, whose square viewBox makes it ask
                for a height equal to its width, pushing rows out of the card. */}
            <div
              aria-hidden="true"
              className="grid h-56 grid-cols-[auto_1fr_auto] grid-rows-1 gap-x-3 sm:h-64"
            >
              {/* Apps: name then icon, so the icon sits next to the lines. */}
              <ul className="flex flex-col">
                {apps.map((app) => (
                  <li
                    key={app.id}
                    className="flex flex-1 items-center justify-end gap-3"
                  >
                    <span className="text-sm font-medium max-sm:hidden">
                      {app.name}
                    </span>
                    {app.tile}
                  </li>
                ))}
              </ul>

              <svg
                viewBox="0 0 100 100"
                preserveAspectRatio="none"
                className="size-full overflow-visible text-primary"
              >
                {routes.map(({ app, d }) => (
                  <path
                    key={app.id}
                    d={d}
                    fill="none"
                    stroke="currentColor"
                    strokeWidth={2}
                    strokeLinecap="round"
                    strokeOpacity={0.6}
                    // Keeps the line 2px wide even though the SVG is stretched.
                    vectorEffect="non-scaling-stroke"
                  />
                ))}

                {/* Traveling dots, drawn after the lines so they sit on top.
                    Hidden for people who ask their system for reduced motion. */}
                <g className="motion-reduce:hidden">
                  {routes.map(({ app, d }, index) => (
                    <SignalDot
                      key={app.id}
                      path={d}
                      delay={index * STAGGER_SECONDS}
                    />
                  ))}
                </g>
              </svg>

              {/* Devices: icon then name, so the icon sits next to the lines. */}
              <ul className="flex flex-col">
                {devices.map((device) => (
                  <li
                    key={device.id}
                    className="flex flex-1 items-center gap-3"
                  >
                    <span className="flex size-10 items-center justify-center rounded-xl bg-muted sm:size-12">
                      <device.icon className="size-5 sm:size-6" />
                    </span>
                    <span className="text-left text-sm font-medium max-sm:hidden">
                      {device.name}
                    </span>
                  </li>
                ))}
              </ul>
            </div>
          </div>
        </CardContent>
      </Card>
    </section>
  )
}
