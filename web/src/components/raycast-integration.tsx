import { ArrowDown } from "lucide-react"

import { DOWNLOAD_CARD_IDS } from "@/components/downloads"
import { RaycastIcon } from "@/components/raycast-icon"
import { RaycastStoreBadge } from "@/components/raycast-store-badge"
import { Button } from "@/components/ui/button"
import { scrollToAndPulse } from "@/lib/scroll-to-and-pulse"
import raycastWidgets from "../../assets/images/audio-router-raycast-widgets.png"

export function RaycastIntegration() {
  return (
    // No card: sits directly on the dark page background, so the text is
    // white (inherited from <body>) and the label is light rose.
    <section
      id="raycast"
      className="mx-auto flex max-w-6xl flex-col items-center px-6 pt-8 text-center"
    >
      <span className="flex size-12 items-center justify-center rounded-2xl bg-white/10 text-[#ff6363] ring-1 ring-white/10">
        <RaycastIcon className="size-6" />
      </span>

      <p className="mt-6 text-sm font-medium text-rose-300">
        Raycast integration
      </p>

      <h2 className="mt-4 font-heading text-3xl font-semibold tracking-tight sm:text-5xl">
        <span className="block">All your audio.</span>
        <span className="block">A keystroke away.</span>
      </h2>

      <p className="mt-6 max-w-2xl text-lg text-pretty text-white/70">
        Switch audio devices, adjust volume and manage your app routing without
        leaving your keyboard. With the Arlowe Audio Router extension for
        Raycast, better sound is always within reach.
      </p>

      <RaycastStoreBadge className="mt-6" />

      <Button asChild variant="secondary" size="sm" className="mt-4">
        <a
          href={`#${DOWNLOAD_CARD_IDS.raycast}`}
          onClick={(event) => {
            event.preventDefault()
            void scrollToAndPulse(DOWNLOAD_CARD_IDS.raycast)
          }}
        >
          Install it locally
          <ArrowDown data-icon="inline-end" />
        </a>
      </Button>

      {/* Trim 14px from the top, 9px from the left, and 15px from the right. */}
      <div className="relative mt-12 aspect-[1496/572] w-full max-w-4xl overflow-hidden rounded-t-[calc(var(--radius-4xl)+4px)] shadow-2xl">
        <img
          src={raycastWidgets}
          alt="Raycast's root search showing the Arlowe Audio Router widgets: device volume rings, routed apps with their status, and the system volume, above the Active Audio Device, Route App Audio and Reset Audio Device commands"
          width={1520}
          height={586}
          loading="lazy"
          className="absolute bottom-0 -left-[0.6%] h-auto w-[101.6%] max-w-none"
        />
      </div>
    </section>
  )
}
