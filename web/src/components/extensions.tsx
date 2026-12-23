import { ArrowDown, Globe } from "lucide-react"
import type { ReactNode } from "react"

import { DOWNLOAD_CARD_IDS } from "@/components/downloads"
import { RaycastIcon } from "@/components/raycast-icon"
import { Button } from "@/components/ui/button"
import { scrollToAndPulse } from "@/lib/scroll-to-and-pulse"
import { cn } from "@/lib/utils"
import browserTabs from "../../assets/images/panel-browser-tabs.png"
import raycastWidgets from "../../assets/images/audio-router-raycast-widgets.png"

/**
 * The two optional extensions, side by side: Raycast and Chrome. Both are
 * still in the works, so each column has a coming soon notice, but they can
 * already be installed locally: the button under it scrolls to the
 * extension's card in Downloads.
 *
 * Sits directly on the dark page background, so the text is white
 * (inherited from <body>) and the label is light rose.
 */
export function Extensions() {
  return (
    <section
      id="extensions"
      className="mx-auto flex max-w-6xl flex-col items-center px-6 py-16 text-center sm:py-24"
    >
      <p className="text-sm font-medium text-rose-300">Extensions</p>

      <h2 className="mt-4 font-heading text-3xl font-semibold tracking-tight sm:text-5xl">
        <span className="block">Your audio.</span>
        <span className="block">Wherever you are.</span>
      </h2>

      <p className="mt-6 max-w-2xl text-lg text-pretty text-white/70">
        Two optional extensions bring Arlowe Audio Router into the tools you
        already use: Raycast for your keyboard, and Chrome for your browser
        tabs.
      </p>

      <div className="mt-12 grid w-full gap-6 text-left md:grid-cols-2">
        <ExtensionColumn
          icon={
            <span className="flex size-12 items-center justify-center rounded-2xl bg-white/10 text-[#ff6363] ring-1 ring-white/10">
              <RaycastIcon className="size-6" />
            </span>
          }
          title="All your audio. A keystroke away."
          description="Switch audio devices, adjust volume and manage your app routing without leaving your keyboard. Commands and widgets put it all in Raycast."
          comingSoon="Coming soon to the Raycast Store"
          downloadId={DOWNLOAD_CARD_IDS.raycast}
          image={
            <img
              src={raycastWidgets}
              alt="Raycast's root search showing the Arlowe Audio Router widgets: device volume rings, routed apps with their status, and the system volume, above the Active Audio Device, Route App Audio and Reset Audio Device commands"
              width={1520}
              height={586}
              loading="lazy"
              className="h-auto w-full"
            />
          }
        />

        <ExtensionColumn
          icon={
            // The same globe tile as the panel tour's Browser Tabs item.
            <span className="flex size-12 items-center justify-center rounded-2xl bg-linear-to-br from-red-500 to-orange-500 text-white shadow-sm">
              <Globe className="size-6" />
            </span>
          }
          title="Every tab. Right in your menu bar."
          description="See what YouTube, Spotify Web, Twitch and other tabs are playing, and play, pause or skip them from the panel. Click a cover to jump to its tab."
          comingSoon="Coming soon to the Chrome Web Store"
          downloadId={DOWNLOAD_CARD_IDS.chrome}
          image={
            // The Google Chrome section, cut from the panel screenshot.
            <img
              src={browserTabs}
              alt="The panel's Google Chrome section: a YouTube video playing in a Chrome tab, with its cover, title, playback buttons and progress"
              width={680}
              height={262}
              loading="lazy"
              className="h-auto w-full"
            />
          }
        />
      </div>
    </section>
  )
}

// One extension: icon, title, text and coming soon notice at the top, its
// picture at the bottom. mt-auto pushes the picture down, so both columns'
// pictures line up even when one text is longer; pt-8 keeps a gap above it.
function ExtensionColumn({
  icon,
  title,
  description,
  comingSoon,
  downloadId,
  image,
}: {
  icon: ReactNode
  title: string
  description: string
  comingSoon: string
  /** Id of the extension's card in the Downloads section. */
  downloadId: string
  image: ReactNode
}) {
  return (
    <div className="flex flex-col rounded-4xl bg-white/5 p-6 ring-1 ring-white/10 sm:p-8">
      {icon}
      <h3 className="mt-6 font-heading text-xl font-semibold tracking-tight sm:text-2xl">
        {title}
      </h3>
      <p className="mt-3 text-base text-pretty text-white/70">{description}</p>
      {/* Not in the store yet, but installable today. A real link, so it
          still works without JavaScript; with it, the scroll ends in a
          pulse on the card. */}
      <div className="mt-6 flex flex-col items-start gap-4">
        <ComingSoon>{comingSoon}</ComingSoon>
        <Button asChild variant="secondary" size="sm">
          <a
            href={`#${downloadId}`}
            onClick={(event) => {
              event.preventDefault()
              void scrollToAndPulse(downloadId)
            }}
          >
            Install it locally
            <ArrowDown data-icon="inline-end" />
          </a>
        </Button>
      </div>
      <div className="mt-auto pt-8">
        <div className="overflow-hidden rounded-2xl shadow-2xl ring-1 ring-white/10">
          {image}
        </div>
      </div>
    </div>
  )
}

// Coming soon notice: a small pill with a pulsing dot. The ping ring is
// hidden for people who ask their system for reduced motion.
function ComingSoon({
  className,
  children,
}: {
  className?: string
  children: ReactNode
}) {
  return (
    <p
      className={cn(
        "inline-flex items-center gap-2 rounded-full bg-white/10 px-3 py-1 text-sm font-medium text-white/80 ring-1 ring-white/10",
        className
      )}
    >
      <span className="relative flex size-2" aria-hidden="true">
        <span className="absolute inline-flex size-full animate-ping rounded-full bg-rose-300 opacity-75 motion-reduce:hidden" />
        <span className="relative inline-flex size-2 rounded-full bg-rose-300" />
      </span>
      {children}
    </p>
  )
}
