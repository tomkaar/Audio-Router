import {
  EyeOff,
  Keyboard,
  Play,
  RefreshCcw,
  SlidersHorizontal,
} from "lucide-react"
import type { LucideIcon } from "lucide-react"

import { Card } from "@/components/ui/card"
import { cn } from "@/lib/utils"

const features: Array<{
  icon: LucideIcon
  title: string
  description: string
  className?: string
}> = [
  {
    icon: SlidersHorizontal,
    title: "Fine-tune every app",
    description: "Independent volume and mute controls.",
    // The bento's wide card: spans two columns from tablet width up.
    className: "md:col-span-2",
  },
  {
    icon: Keyboard,
    title: "Your keys. Your device.",
    description: "Choose what your Mac's volume keys control.",
  },
  {
    icon: RefreshCcw,
    title: "Set it and forget it",
    description:
      "Routing preferences are restored when your devices reconnect.",
  },
  {
    icon: Play,
    title: "Stay in control",
    description: "Control Spotify and Apple Music from the menu bar.",
  },
  {
    icon: EyeOff,
    title: "Less clutter. More control.",
    description: "Hide audio devices you never use.",
  },
]

export function Features() {
  return (
    <section className="mx-auto max-w-6xl px-6 py-8">
      <h2 className="text-center font-heading text-3xl font-semibold tracking-tight sm:text-5xl">
        <span className="block">Small app.</span>
        <span className="block">Thoughtful details.</span>
      </h2>

      {/* Bento grid. Phone: one column. Tablet (md): 2 columns, the wide card
          on its own row, then 2 × 2. Desktop (lg): 3 columns, the wide card
          next to the keys card, then the last three in a row. */}
      <ul className="mt-12 grid gap-4 md:grid-cols-2 lg:grid-cols-3">
        {features.map((feature) => (
          <li key={feature.title} className={cn("flex", feature.className)}>
            {/* Translucent "glass" cards so the text stays light on the dark
                page. cn() merges classes, so these replace the Card's default
                white background, dark text, ring and shadow. */}
            <Card className="min-h-48 w-full justify-between bg-white/5 px-6 text-white shadow-none ring-white/10 backdrop-blur-sm">
              <span className="flex size-10 items-center justify-center rounded-xl bg-white/10 text-rose-300 ring-1 ring-white/10">
                <feature.icon className="size-5" aria-hidden="true" />
              </span>
              <div>
                <h3 className="font-heading text-lg font-semibold">
                  {feature.title}
                </h3>
                <p className="mt-1 text-base text-white/70">
                  {feature.description}
                </p>
              </div>
            </Card>
          </li>
        ))}
      </ul>
    </section>
  )
}
