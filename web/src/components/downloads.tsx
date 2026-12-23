import { ArrowUpRight, Check, Download, Globe } from "lucide-react"
import type { ReactNode } from "react"

import { ArloweIcon } from "@/components/arlowe-icon"
import { RaycastIcon } from "@/components/raycast-icon"
import { Button } from "@/components/ui/button"
import { Card } from "@/components/ui/card"
import { LATEST_RELEASE_URL, SETUP_URL, externalLinkProps } from "@/lib/links"

// Ids of the download cards: the header's and the hero's Download buttons
// (the app) and the Extensions section's buttons scroll to these and pulse them
// (lib/scroll-to-and-pulse.ts).
export const DOWNLOAD_CARD_IDS = {
  app: "download-app",
  raycast: "download-raycast",
  chrome: "download-chrome",
} as const

// The install steps match what the release workflow publishes
// (.github/workflows/release.yml): Arlowe-<version>.zip for the app, the
// Raycast extension as a source zip run in Raycast's developer mode, and the
// Chrome extension as a zip loaded unpacked (the docs' Browser Tabs page).
export function Downloads() {
  return (
    // On the dark page background, so the text is white (from <body>).
    <section
      id="download"
      className="mx-auto max-w-6xl border-b border-b-accent/25 px-6 py-16 text-center sm:py-24"
    >
      <p className="text-sm font-medium text-rose-300">Download</p>

      <h2 className="mt-4 font-heading text-3xl font-semibold tracking-tight sm:text-5xl">
        Get Arlowe Audio Router.
      </h2>

      <p className="mx-auto mt-6 max-w-2xl text-lg text-pretty text-white/70">
        Start with the Mac app. Add the extensions whenever you like.
      </p>

      {/* The Mac app is the standout (left, both rows tall from md up); the
          two optional extensions share the right column. */}
      <div className="mx-auto mt-12 grid max-w-5xl gap-4 text-left md:grid-cols-5">
        <AppCard />
        <ExtensionCard
          id={DOWNLOAD_CARD_IDS.raycast}
          icon={
            <span className="flex size-10 items-center justify-center rounded-xl bg-white/10 text-[#ff6363] ring-1 ring-white/10">
              <RaycastIcon className="size-5" />
            </span>
          }
          title="Raycast extension"
          description={
            <>
              Commands and widgets in Raycast. Unzip the source, then run{" "}
              <Code>npm ci && npm run dev</Code> once. Needs Node 23.6 or later.
            </>
          }
        />
        <ExtensionCard
          id={DOWNLOAD_CARD_IDS.chrome}
          icon={
            // The same globe tile as the panel tour and the Extensions
            // section.
            <span className="flex size-10 items-center justify-center rounded-xl bg-linear-to-br from-red-500 to-orange-500 text-white shadow-sm">
              <Globe className="size-5" />
            </span>
          }
          title="Chrome extension"
          description={
            <>
              Browser tabs in the panel. Unzip it somewhere to keep, then in{" "}
              <Code>chrome://extensions</Code> turn on Developer mode and choose
              Load unpacked.
            </>
          }
        />
      </div>

      <p className="mt-8 text-sm text-white/70">
        Prefer to build it yourself?{" "}
        <a
          href={SETUP_URL}
          {...externalLinkProps(SETUP_URL)}
          className="font-medium text-white underline-offset-4 hover:underline"
        >
          Read the setup guide
        </a>
      </p>
    </section>
  )
}

const appHighlights = [
  "Free & open source",
  "macOS 26 or later",
  "Powers both extensions",
]

// The Mac app: the one download everyone needs, so it stands out. Larger,
// tinted with the app icon's Barberry colors, with a brighter ring.
// tabIndex -1, like the extension cards: scrollToAndPulse moves focus here.
function AppCard() {
  return (
    <Card
      id={DOWNLOAD_CARD_IDS.app}
      tabIndex={-1}
      className="bg-white/5 bg-linear-to-br from-[#B74454]/35 to-[#71365B]/45 px-6 text-white shadow-2xl ring-rose-300/30 backdrop-blur-sm outline-none sm:px-8 md:col-span-3 md:row-span-2"
    >
      <div className="flex items-start justify-between gap-4">
        <ArloweIcon winkOnHover className="size-16 drop-shadow-lg" />
        <span className="rounded-full bg-white/15 px-3 py-1 text-xs font-medium tracking-wider uppercase ring-1 ring-white/20">
          Start here
        </span>
      </div>
      <div>
        <h3 className="font-heading text-2xl font-semibold tracking-tight">
          Arlowe Audio Router for Mac
        </h3>
        <p className="mt-2 text-base text-pretty text-white/75">
          The menu bar app, and the heart of it all: both extensions talk to it.
          Download the zip, open it, and drag Arlowe to Applications.
        </p>
        <ul className="mt-6 grid gap-2 text-sm text-white/80">
          {appHighlights.map((item) => (
            <li key={item} className="flex items-center gap-2">
              <Check className="size-4 text-rose-300" aria-hidden="true" />
              {item}
            </li>
          ))}
        </ul>
      </div>
      <div className="mt-auto pt-2">
        <Button asChild size="lg">
          <a
            href={LATEST_RELEASE_URL}
            target="_blank"
            rel="noopener noreferrer"
          >
            <Download data-icon="inline-start" />
            Download latest release
          </a>
        </Button>
      </div>
    </Card>
  )
}

// An optional extension: a smaller, quieter glass card. Both download from
// the latest release, so both buttons go there. tabIndex -1: not in the tab
// order, but scrollToAndPulse can move focus here.
function ExtensionCard({
  id,
  icon,
  title,
  description,
}: {
  id: string
  icon: ReactNode
  title: string
  description: ReactNode
}) {
  return (
    <Card
      id={id}
      tabIndex={-1}
      size="sm"
      className="bg-white/5 px-6 text-white shadow-none ring-white/10 backdrop-blur-sm outline-none md:col-span-2"
    >
      <div className="flex items-center gap-3">
        {icon}
        <div>
          <h3 className="font-heading text-lg font-semibold">{title}</h3>
          <p className="text-xs text-white/60">Optional · Needs the Mac app</p>
        </div>
      </div>
      <p className="text-sm text-pretty text-white/70">{description}</p>
      <div className="mt-auto pt-1">
        <Button asChild variant="secondary">
          <a
            href={LATEST_RELEASE_URL}
            target="_blank"
            rel="noopener noreferrer"
          >
            Get the extension
            <ArrowUpRight data-icon="inline-end" />
          </a>
        </Button>
      </div>
    </Card>
  )
}

function Code({ children }: { children: ReactNode }) {
  return (
    <code className="rounded bg-white/10 px-1.5 py-0.5 font-mono text-[0.85em] text-white">
      {children}
    </code>
  )
}
