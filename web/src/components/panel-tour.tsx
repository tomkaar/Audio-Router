import { useState } from "react"
import {
  EyeOff,
  FileBraces,
  Globe,
  Keyboard,
  Mic,
  Music,
  Power,
  Route,
  Volume2,
} from "lucide-react"

import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from "@/components/ui/accordion"
import { Card } from "@/components/ui/card"
import { cn } from "@/lib/utils"
import panelImage from "../../assets/images/audio-router-panel.png"

// The panel image's size in pixels. The regions below are measured in its
// pixels: after swapping in a new screenshot, update this and the regions.
const IMAGE = { width: 680, height: 1498 }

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

// A whole panel section, from its top to its bottom pixel row: they all share
// the same horizontal span, 14px in from either edge.
const fullWidth = (top: number, bottom: number) =>
  px(14, top, IMAGE.width - 28, bottom - top)

// Each item gets an icon on a colored gradient tile, in the style of macOS
// System Settings icons, and one or more regions to highlight.
const sections: Array<{
  id: string
  title: string
  icon: typeof Music
  tile: string
  description: string
  regions: Array<Region>
}> = [
  {
    id: "currently-playing",
    title: "Currently Playing",
    icon: Music,
    tile: "from-pink-500 to-rose-500",
    description:
      "See what Spotify and Apple Music are playing, and play, pause or skip without leaving what you're doing. Turn on System Players for apps like Podcasts and Safari.",
    regions: [fullWidth(80, 323)],
  },
  {
    id: "browser-tabs",
    title: "Browser Tabs",
    icon: Globe,
    tile: "from-red-500 to-orange-500",
    description:
      "With the Chrome extension, YouTube, Spotify Web, Twitch and other tabs get a section of their own, with the same controls. Click a cover to jump to its tab.",
    regions: [fullWidth(332, 575)],
  },
  {
    id: "output-devices",
    title: "Output Devices",
    icon: Volume2,
    tile: "from-sky-400 to-blue-600",
    description: "Set the volume of every speaker and headphone, side by side.",
    regions: [fullWidth(582, 792)],
  },
  {
    id: "input-devices",
    title: "Input Devices",
    icon: Mic,
    tile: "from-orange-400 to-amber-500",
    description: "Adjust the input level of every microphone, side by side.",
    regions: [fullWidth(805, 1021)],
  },
  {
    id: "hide-devices",
    title: "Hide Devices",
    icon: EyeOff,
    tile: "from-emerald-400 to-teal-600",
    description:
      "Use the eye button to hide outputs and inputs you never use, like a monitor's speakers, and keep the panel tidy.",
    // The eye buttons in the Output Devices and Input Devices headers.
    regions: [px(529, 584, 57, 44), px(539, 807, 57, 45)],
  },
  {
    id: "volume-keys",
    title: "Volume Keys",
    icon: Keyboard,
    tile: "from-fuchsia-500 to-purple-600",
    description:
      "Choose which device your keyboard's volume keys control. The keyboard button lists every output, or pick System Default to follow macOS.",
    // The keyboard button in the Output Devices header, right of the eye.
    regions: [px(599, 584, 56, 44)],
  },
  {
    id: "routed-apps",
    title: "Routed Apps",
    icon: Route,
    tile: "from-violet-500 to-indigo-600",
    description:
      "Send each app to its own output device with its own volume. Routes come back on their own when a device reconnects.",
    regions: [fullWidth(1030, 1341)],
  },
  {
    id: "launch-at-login",
    title: "Launch at Login",
    icon: Power,
    tile: "from-lime-400 to-green-600",
    description:
      "Turn it on once and Arlowe Audio Router starts with your Mac, so it's always waiting in your menu bar.",
    regions: [fullWidth(1378, 1437)],
  },
  {
    id: "settings-file",
    title: "One Settings File",
    icon: FileBraces,
    tile: "from-slate-500 to-slate-700",
    description:
      "Everything Arlowe Audio Router knows lives in a single settings.json. Show settings.json reveals it in Finder, ready to back up or share.",
    // The "Show settings.json" button in the bottom left.
    regions: [px(14, 1435, 239, 43)],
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

// The hole's corner radius, in percent of the image's width: about 12px at
// the panel's usual 340px. The image is taller than wide, so the same length
// is a smaller percent of its height; ASPECT converts between the two.
const CORNER = 3.5
const ASPECT = IMAGE.width / IMAGE.height

// The panel's own corner radius: 34px in the image.
const PANEL_RADIUS = `${(34 / IMAGE.width) * 100}% / ${(34 / IMAGE.height) * 100}%`
// Points along each rounded corner. More is smoother; 7 looks round at this
// size.
const CORNER_POINTS = 7

const pct = (value: number) => `${+value.toFixed(3)}%`

// The dimming layer's shape: the whole panel with a rounded hole per slot.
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
    // Close the outline back at its first point.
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
 * on the image; the rest of the panel is dimmed.
 */
export function PanelTour() {
  // The open item's id; "" when every item is closed.
  const [openId, setOpenId] = useState(sections[0].id)
  // The last opened item. When every item is closed, the highlight stays on
  // it while it fades out, instead of jumping somewhere first.
  const [shownId, setShownId] = useState(sections[0].id)
  const isOpen = openId !== ""
  const shown =
    sections.find((section) => section.id === shownId) ?? sections[0]

  return (
    // Dark card in the page's gradient, with light text. It straddles the
    // hero's white/dark boundary; data-header-dark keeps the header's text
    // light while the card is under it, even over the white strip behind.
    <Card
      id="features"
      data-header-dark
      className="gradient-bg p-6 text-white shadow-2xl sm:p-8"
    >
      <div className="grid gap-8 lg:grid-cols-2 lg:gap-12">
        <div>
          {/* px-4 matches the accordion triggers' padding, so the heading and
              intro line up with the item titles below. h2: the hero's title
              is the page's h1. */}
          <div className="px-4 pt-8">
            <h2 className="font-heading text-2xl font-semibold tracking-tight sm:text-3xl">
              Everything in one panel.
            </h2>
            <p className="mt-3 text-base text-pretty text-white/70">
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
                className="border-white/10 data-open:bg-transparent"
              >
                {/* items-center: the trigger defaults to items-start, which
                    would put the chevron at the top of the taller tile row. */}
                {/* The chevron's color is set on the trigger: the component
                    gives it text-muted-foreground, too dark on this card. */}
                <AccordionTrigger className="items-center text-base **:data-[slot=accordion-trigger-icon]:text-white/60">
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
                <AccordionContent className="text-base text-white/70">
                  {section.description}
                </AccordionContent>
              </AccordionItem>
            ))}
          </Accordion>
        </div>

        <div className="flex justify-center rounded-3xl p-6 sm:p-10">
          {/* self-start: keep this box exactly as tall as the image. When the
              accordion column is taller, the flex row would otherwise stretch
              it, and the highlight's percentages would no longer match the
              image. */}
          <div className="relative w-full max-w-85 self-start">
            <img
              src={panelImage}
              alt="The Arlowe Audio Router menu bar panel: what Spotify and a Chrome tab are playing, output and input device volumes, and Music and Spotify routed to different devices"
              width={IMAGE.width}
              height={IMAGE.height}
              fetchPriority="high"
              className="block h-auto w-full drop-shadow-xl"
            />

            {/* Highlight layer, clipped to the panel's rounded shape. The
                panel's corner radius as one elliptical radius, in percent
                of the image's width and height. */}
            <div
              aria-hidden="true"
              className="pointer-events-none absolute inset-0 overflow-hidden"
              style={{ borderRadius: PANEL_RADIUS }}
            >
              {/* Dimming: a dark layer with holes over the highlighted
                  regions. Its clip-path animates between sections. */}
              <div
                className={cn(
                  "absolute inset-0 bg-[rgb(23_21_46/0.35)] transition-[clip-path,opacity] duration-500 ease-out motion-reduce:transition-none",
                  isOpen ? "opacity-100" : "opacity-0"
                )}
                style={{ clipPath: dimClipPath(shown.regions) }}
              />
            </div>
          </div>
        </div>
      </div>
    </Card>
  )
}
