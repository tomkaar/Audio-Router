import { ArrowDown, Check } from "lucide-react"

import { ArloweIntro } from "@/components/arlowe-intro"
import { BrushBackdrop } from "@/components/brush-backdrop"
import { DOWNLOAD_CARD_IDS } from "@/components/downloads"
import { PanelTour } from "@/components/panel-tour"
import { Button } from "@/components/ui/button"
import { scrollToAndPulse } from "@/lib/scroll-to-and-pulse"

const highlights = ["Free & open source", "macOS 26+"]

export function Hero() {
  return (
    // -mt-16 pulls the hero up under the sticky header (h-16), and the extra top
    // padding makes up for it, so the header sits on the white background.
    <section className="-mt-16 pb-16">
      {/* Text part: full-width white background. data-header-light tells the
          header this area is white (see site-header.tsx). */}
      <div data-header-light className="relative bg-background text-foreground">
        {/* A very faint brush-stroke texture behind the text. */}
        <BrushBackdrop />

        <div className="relative mx-auto flex max-w-6xl flex-col items-center px-6 pt-32 pb-16 text-center sm:pt-40">
          {/* Arlowe, large, painting itself in with a brush stroke as the
              page opens (arlowe-intro.tsx). */}
          <ArloweIntro className="mb-8 w-24 drop-shadow-xl sm:w-32" />

          <p className="text-sm font-medium text-primary">
            Audio control, made simple.
          </p>

          <h1 className="mt-4 max-w-4xl font-heading text-5xl font-semibold tracking-tight text-balance sm:text-7xl">
            Meet your little audio companion.
          </h1>

          <p className="mt-6 max-w-2xl text-lg text-pretty text-muted-foreground">
            Arlowe Audio Router is a native macOS app that gives every
            application its own audio output and volume. All from your menu bar.
          </p>

          {/* Scrolls to the Mac app's card in Downloads and pulses it, like
              the header's Download button. A real link, so it still works
              without JavaScript. */}
          <Button asChild size="lg" className="mt-10">
            <a
              href={`#${DOWNLOAD_CARD_IDS.app}`}
              onClick={(event) => {
                event.preventDefault()
                void scrollToAndPulse(DOWNLOAD_CARD_IDS.app)
              }}
            >
              Get Arlowe Audio Router for Mac
              <ArrowDown data-icon="inline-end" />
            </a>
          </Button>

          <ul className="mt-6 flex flex-wrap justify-center gap-x-6 gap-y-2 text-sm text-muted-foreground">
            {highlights.map((item) => (
              <li key={item} className="flex items-center gap-1.5">
                <Check className="size-4 text-primary" aria-hidden="true" />
                {item}
              </li>
            ))}
          </ul>
        </div>
      </div>

      {/* Tour part (accordion + panel image): the wrapper is exactly as tall
          as the tour card, so a white strip at h-1/2 ends at the card's
          vertical middle. The top half sits on white, the bottom half on the
          page's dark gradient. */}
      <div className="relative">
        {/* Also white, so also data-header-light: once its bottom edge (where
            white turns dark) scrolls under the header, the header switches to
            white text. */}
        <div
          aria-hidden="true"
          data-header-light
          className="absolute inset-x-0 top-0 h-1/2 bg-background"
        />
        <div className="relative mx-auto max-w-6xl px-6">
          <PanelTour />
        </div>
      </div>
    </section>
  )
}
