import { useState } from "react"
import {
  EyeOff,
  Gauge,
  Keyboard,
  Music,
  Plug,
  Route,
  SlidersHorizontal,
  Terminal,
} from "lucide-react"

import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from "@/components/ui/accordion"
import { Card } from "@/components/ui/card"
import { cn } from "@/lib/utils"
import closedImg from "../../assets/images/panel-tour/closed.png"
import cliOpenImg from "../../assets/images/panel-tour/cli-open.png"
import currentlyPlayingOpenImg from "../../assets/images/panel-tour/currently-playing-open.png"
import manageDevicesOpenImg from "../../assets/images/panel-tour/manage-devices-open.png"
import mcpOpenImg from "../../assets/images/panel-tour/mcp-open.png"
import routedAppsOpenImg from "../../assets/images/panel-tour/routed-apps-open.png"
import volumeOverlayImg from "../../assets/images/panel-tour/volume-overlay.png"
import volumeOverlayOpenImg from "../../assets/images/panel-tour/volume-overlay-open.png"

// The panel image's size in pixels. Regions below are measured in its pixels:
// after swapping in a new screenshot, update this and the regions. The frames
// are masked to just the panel's rounded rectangle; outside the panel is
// transparent, so the card behind shows through. Each section's regions are
// measured against its own open frame (or the baseline closed frame for
// sections without an open frame); the lower rows move between frames as the
// panel's expanded sections push things down, so coordinates can't be shared.
const IMAGE = { width: 710, height: 1200 }
const CLOSED_IMAGE_HEIGHT = 705

// A highlighted area of the panel image, in percent of the image's size, so
// it lines up at any display size.
type Region = { top: number; left: number; width: number; height: number }

// A region from image pixels: x and y of its top-left corner, then its size.
const px = (x: number, y: number, width: number, height: number): Region => ({
  left: (x / IMAGE.width) * 100,
  top: (y / IMAGE.height) * 100,
  width: (width / IMAGE.width) * 100,
  height: (height / IMAGE.height) * 100,
})

// A whole panel row, from its top to its bottom pixel row: all rows share the
// same horizontal span, from the left to the right edge of the panel card.
const fullRow = (top: number, bottom: number) =>
  px(5, top, 700, bottom - top)

type Section = {
  id: string
  title: string
  icon: typeof Music
  tile: string
  description: string
  // Highlighted areas in the panel image when this item is open.
  regions: Array<Region>
  // The expanded frame and its height through the last non-transparent row.
  // Sections that highlight an always-visible control use the closed frame.
  openImage?: { src: string; height: number }
  // Extra accordion body rendered under the description (e.g. a screenshot
  // for Volume Overlay).
  extraContent?: React.ReactNode
}

const sections: Array<Section> = [
  {
    id: "currently-playing",
    title: "Currently Playing",
    icon: Music,
    tile: "from-pink-500 to-rose-500",
    description:
      "See what Spotify, Apple Music and other players are doing, and play, pause or skip without leaving what you're doing. Turn System Players on for apps like Podcasts and Safari.",
    openImage: { src: currentlyPlayingOpenImg, height: 1193 },
    // Two regions in the Currently Playing open frame: the whole expanded
    // Currently Playing block (header + both song cards), and the expanded
    // System Players block (header + description + Show System Players
    // toggle) that sits further down the panel because CP's expansion moves
    // everything below.
    regions: [fullRow(86, 526), fullRow(746, 911)],
  },
  {
    id: "manage-devices",
    title: "Manage Devices",
    icon: SlidersHorizontal,
    tile: "from-sky-400 to-blue-600",
    description:
      "Set the volume of every output and every input, side by side. Expand a device group to reveal sliders for each speaker, headphone and microphone.",
    openImage: { src: manageDevicesOpenImg, height: 1045 },
    // Both Output Devices and Input Devices are expanded in this frame, so
    // the highlight spans from the Output header through the last input
    // slider.
    regions: [fullRow(151, 611)],
  },
  {
    id: "hide-devices",
    title: "Hide Devices",
    icon: EyeOff,
    tile: "from-emerald-400 to-teal-600",
    description:
      "Use the eye button to hide outputs and inputs you never use, like a monitor's speakers, and keep the panel tidy.",
    // The two eye buttons in the Output Devices and Input Devices headers,
    // measured on the baseline closed frame.
    regions: [px(540, 149, 60, 55), px(550, 211, 60, 55)],
  },
  {
    id: "volume-keys",
    title: "Volume Keys",
    icon: Keyboard,
    tile: "from-fuchsia-500 to-purple-600",
    description:
      "Choose which device your keyboard's volume keys control. The keyboard button lists every output, or pick System Default to follow macOS.",
    // The keyboard button in the Output Devices header, right of the eye,
    // measured on the baseline closed frame.
    regions: [px(608, 149, 61, 56)],
  },
  {
    id: "routed-apps",
    title: "Routed Apps",
    icon: Route,
    tile: "from-violet-500 to-indigo-600",
    description:
      "Send each app to its own output device with its own volume. Routes come back on their own when a device reconnects.",
    openImage: { src: routedAppsOpenImg, height: 978 },
    // The expanded Routed Apps block: header plus the Music and Spotify rows
    // with their device names and sliders.
    regions: [fullRow(271, 616)],
  },
  {
    id: "volume-overlay",
    title: "Volume Overlay",
    icon: Gauge,
    tile: "from-amber-400 to-orange-500",
    description:
      "Arlowe's own on-screen overlay for the volume keys. It shows which device you're changing, so you always know whether the next press will nudge your speakers or your headphones.",
    openImage: { src: volumeOverlayOpenImg, height: 951 },
    // Volume Overlay header through the description, the Show Volume Overlay
    // toggle and the Position segmented control (Left / Middle / Right).
    regions: [fullRow(571, 811)],
    extraContent: (
      <img
        src={volumeOverlayImg}
        alt="The Arlowe volume overlay: a compact pill showing the active device's icon and a volume bar."
        className="mx-auto mt-4 block w-full max-w-sm rounded-xl shadow-lg"
      />
    ),
  },
  {
    id: "mcp",
    title: "MCP Server",
    icon: Plug,
    tile: "from-cyan-400 to-teal-600",
    description:
      "Lets any MCP-compatible assistant call Arlowe's tools. Turn on only the categories you want — Observe, Adjust or Route — so AI can read the state, change volumes or move apps between devices.",
    openImage: { src: mcpOpenImg, height: 1049 },
    // MCP Server header through the description and the MCP Enabled /
    // Observe / Adjust / Route toggles.
    regions: [fullRow(414, 814)],
  },
  {
    id: "cli",
    title: "Command Line Tool",
    icon: Terminal,
    tile: "from-slate-500 to-slate-700",
    description:
      "The arlowe CLI installs to /usr/local/bin/arlowe, with commands for listing devices, setting volumes and routing apps. Handy for scripts, aliases and quick checks from the terminal.",
    openImage: { src: cliOpenImg, height: 810 },
    // Command Line Tool header through the install path line and Uninstall
    // button.
    regions: [fullRow(460, 617)],
  },
]

// The dimming has a fixed number of holes (slots): as many as the section
// with the most regions. A section with fewer collapses its spare slots to
// zero size at the middle of its first region, so they grow out of / shrink
// into it.
const SLOTS = Math.max(...sections.map((section) => section.regions.length))

function slotRegion(regions: Array<Region>, slot: number): Region {
  const own = regions.at(slot)
  if (own) return own
  const first = regions[0]
  return {
    top: first.top + first.height / 2,
    left: first.left + first.width / 2,
    width: 0,
    height: 0,
  }
}

// The hole's corner radius, in percent of the image's width.
const CORNER = 2.0
const ASPECT = IMAGE.width / IMAGE.height

// Points along each rounded corner. More is smoother; 7 looks round at this
// size.
const CORNER_POINTS = 7

const pct = (value: number) => `${+value.toFixed(3)}%`

// The dimming layer's shape: the whole image with a rounded hole per slot.
// clip-path's evenodd rule turns the inner outlines into holes. A polygon
// can't have curves, so each corner is a short run of points along a quarter
// circle. The polygon always has the same number of points (spare slots are
// zero-size holes), which is what lets the browser animate it between
// sections.
function dimClipPath(regions: Array<Region>) {
  const hole = ({ top, left, width, height }: Region) => {
    // Clamp the radius so small regions become pills, not overlapping arcs.
    const rx = Math.min(CORNER, width / 2, height / 2 / ASPECT)
    const ry = rx * ASPECT
    const right = left + width
    const bottom = top + height
    // Each corner's arc: its circle's center and starting angle, clockwise
    // from the top-right corner (the y axis points down).
    const corners: Array<[number, number, number]> = [
      [right - rx, top + ry, -90],
      [right - rx, bottom - ry, 0],
      [left + rx, bottom - ry, 90],
      [left + rx, top + ry, 180],
    ]
    const points = corners.flatMap(([cx, cy, start]) =>
      Array.from({ length: CORNER_POINTS }, (_, i) => {
        const angle = ((start + (90 * i) / (CORNER_POINTS - 1)) * Math.PI) / 180
        return `${pct(cx + rx * Math.cos(angle))} ${pct(cy + ry * Math.sin(angle))}`
      })
    )
    return [...points, points[0]].join(", ")
  }
  const holes = Array.from({ length: SLOTS }, (_, slot) =>
    hole(slotRegion(regions, slot))
  )
  return `polygon(evenodd, 0% 0%, 100% 0%, 100% 100%, 0% 100%, 0% 0%, ${holes.join(", 0% 0%, ")}, 0% 0%)`
}


/**
 * The hero's interactive tour: an accordion with one item per panel section
 * (left) and the panel image (right). The open item's section is highlighted
 * on the image; the rest of the panel is dimmed. Clicking a highlighted
 * region opens its accordion item, so the two sides stay in sync.
 */
export function PanelTour() {
  // The open item's id; "" when every item is closed.
  const [openId, setOpenId] = useState<string>(sections[0].id)
  // The last opened item. When every item is closed, the highlight stays on
  // it while it fades out, instead of jumping somewhere first.
  const [shownId, setShownId] = useState(sections[0].id)
  const isOpen = openId !== ""
  const shown =
    sections.find((section) => section.id === shownId) ?? sections[0]
  const expandedFrame = isOpen ? shown.openImage : undefined
  const visibleHeight = expandedFrame?.height ?? CLOSED_IMAGE_HEIGHT

  const openSection = (id: string) => {
    setOpenId(id)
    setShownId(id)
  }

  return (
    // overflow-visible overrides the Card's default overflow-hidden so the
    // sticky image column can anchor to the viewport — any ancestor with
    // overflow:hidden disables position:sticky in its subtree.
    <Card
      id="features"
      data-header-light
      className="panel-tour overflow-visible p-6 shadow-2xl ring-0 sm:p-8"
    >
      <div className="grid gap-8 lg:grid-cols-2 lg:gap-12">
        <div>
          {/* px-4 matches the accordion triggers' padding, so the heading and
              intro line up with the item titles below. h2: the hero's title
              is the page's h1. */}
          <div className="px-4 pt-8">
            <h2 className="font-heading text-2xl font-semibold tracking-tight sm:text-3xl">
              Everything in{" "}
              <span className="inline-block bg-(image:--panel-border-gradient) bg-clip-text text-transparent forced-colors:text-current">
                one panel
              </span>
              .
            </h2>
            <p className="mt-3 text-base text-pretty text-muted-foreground">
              Click Arlowe in your menu bar and it's all there. Open a section
              to see where it lives.
            </p>
          </div>

          <Accordion
            type="single"
            collapsible
            value={openId}
            onValueChange={(value) => {
              setOpenId(value)
              if (value) setShownId(value)
            }}
            className="mt-6 rounded-none border-0"
          >
            {sections.map((section) => (
              <AccordionItem
                key={section.id}
                value={section.id}
                className="data-open:bg-transparent"
              >
                {/* items-center: the trigger defaults to items-start, which
                    would put the chevron at the top of the taller tile row. */}
                <AccordionTrigger className="items-center text-base">
                  <span className="flex items-center gap-3">
                    {/* The tile tilts on hover and grows while its item is
                        open: the group-hover and group-aria-expanded variants
                        (on the accordion-trigger group) react to the trigger's
                        hover and aria-expanded state. Off with reduced motion. */}
                    <span
                      aria-hidden="true"
                      className={cn(
                        "flex size-8 shrink-0 items-center justify-center rounded-lg bg-linear-to-br text-white shadow-sm transition-transform duration-300 group-hover/accordion-trigger:-rotate-6 group-aria-expanded/accordion-trigger:scale-110 motion-reduce:transition-none",
                        section.tile
                      )}
                    >
                      <section.icon className="size-4" />
                    </span>
                    {section.title}
                  </span>
                </AccordionTrigger>
                <AccordionContent className="text-base text-muted-foreground">
                  {section.description}
                  {section.extraContent}
                </AccordionContent>
              </AccordionItem>
            ))}
          </Accordion>
        </div>

        {/* lg:sticky keeps the panel image in view while the accordion
            column scrolls past. self-start stops the grid row from
            stretching the image box, which sticky would otherwise anchor to
            the whole row. top-24 leaves room for the sticky site header
            above. Padding is dropped on lg so the sticky container is
            close to the image's own height — the stick range equals
            (accordion column height − image height − top offset), so every
            padded pixel is a pixel of sticky range we lose. */}
        <div className="flex justify-center rounded-3xl p-6 sm:p-10 lg:sticky lg:top-24 lg:self-start lg:p-0">
          {/* Reserve space only through the last visible row. The screenshots,
              mask and highlights still share the full image coordinates. */}
          <div
            className="relative w-full max-w-[26rem] self-start overflow-clip transition-[aspect-ratio] duration-[400ms] ease-out [overflow-clip-margin:1.5rem] motion-reduce:transition-none"
            style={{ aspectRatio: `${IMAGE.width} / ${visibleHeight}` }}
          >
            <div
              className="absolute inset-x-0 top-0"
              style={{ aspectRatio: `${IMAGE.width} / ${IMAGE.height}` }}
            >
              <img
                src={closedImg}
                alt="The Arlowe Audio Router menu bar panel: Currently Playing, Output and Input Devices, Routed Apps and settings for System Players, the MCP server, the CLI and the volume overlay."
                width={IMAGE.width}
                height={IMAGE.height}
                fetchPriority="high"
                className={cn(
                  "pointer-events-none block h-auto w-full drop-shadow-xl transition-opacity duration-[400ms] ease-out motion-reduce:transition-none",
                  expandedFrame ? "opacity-0" : "opacity-100"
                )}
              />
              {/* Expanded frames crossfade in the same fixed image area. */}
              {sections.map(
                ({ id, openImage }) =>
                  openImage && (
                    <img
                      key={id}
                      src={openImage.src}
                      alt=""
                      aria-hidden="true"
                      width={IMAGE.width}
                      height={IMAGE.height}
                      className={cn(
                        "pointer-events-none absolute inset-0 block h-auto w-full transition-opacity duration-[400ms] ease-out motion-reduce:transition-none",
                        expandedFrame === openImage
                          ? "opacity-100"
                          : "opacity-0"
                      )}
                    />
                  )
              )}

              {/* Dimming: a dark layer with holes over the highlighted
                regions. Its clip-path animates between sections. The
                mask-image clips the dim to the active frame's panel shape:
                the frames are transparent outside the panel, so the mask
                limits the dim to pixels the panel actually fills. */}
              <div
                aria-hidden="true"
                className={cn(
                  "pointer-events-none absolute inset-0 bg-[rgb(23_21_46/0.35)] transition-[clip-path,opacity] duration-[400ms] ease-out motion-reduce:transition-none",
                  isOpen ? "opacity-100" : "opacity-0"
                )}
                style={{
                  clipPath: dimClipPath(shown.regions),
                  maskImage: `url(${expandedFrame?.src ?? closedImg})`,
                  WebkitMaskImage: `url(${expandedFrame?.src ?? closedImg})`,
                  maskSize: "100% 100%",
                  WebkitMaskSize: "100% 100%",
                  maskRepeat: "no-repeat",
                  WebkitMaskRepeat: "no-repeat",
                }}
              />

              {/* Clickable hotspots: only the active section's regions are
                rendered as buttons. Each open frame has its own layout —
                every section's row shifts when the sections above it expand
                or collapse — so a global button map would point to the
                wrong rows in frames other than the one it was measured
                against. Users navigate between sections through the
                accordion on the left. */}
              {isOpen &&
                shown.regions.map((region, index) => (
                  <button
                    key={`${shown.id}-${index}`}
                    type="button"
                    aria-label={`${shown.title} highlight`}
                    onClick={() => openSection(shown.id)}
                    className="absolute cursor-pointer rounded-md focus-visible:ring-2 focus-visible:ring-white/80 focus-visible:outline-none"
                    style={{
                      top: `${region.top}%`,
                      left: `${region.left}%`,
                      width: `${region.width}%`,
                      height: `${region.height}%`,
                    }}
                  />
                ))}
            </div>
          </div>
        </div>
      </div>
    </Card>
  )
}
