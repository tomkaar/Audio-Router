import { RaycastIcon } from "@/components/raycast-icon"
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

      {/* Coming soon notice: a small pill with a pulsing dot. The ping ring
          is hidden for people who ask their system for reduced motion. */}
      <p className="mt-6 inline-flex items-center gap-2 rounded-full bg-white/10 px-3 py-1 text-sm font-medium text-white/80 ring-1 ring-white/10">
        <span className="relative flex size-2" aria-hidden="true">
          <span className="absolute inline-flex size-full animate-ping rounded-full bg-rose-300 opacity-75 motion-reduce:hidden" />
          <span className="relative inline-flex size-2 rounded-full bg-rose-300" />
        </span>
        Coming soon to the Raycast Store
      </p>

      <img
        src={raycastWidgets}
        alt="Raycast's root search showing the Arlowe Audio Router widgets: device volume rings, routed apps with their status, and the system volume, above the Active Audio Device, Route App Audio and Reset Audio Device commands"
        width={1520}
        height={586}
        loading="lazy"
        className="mt-12 h-auto w-full max-w-4xl rounded-t-4xl shadow-2xl"
      />
    </section>
  )
}
