import { Apple, ArrowUpRight, Check, ShieldCheck } from "lucide-react"
import type { LucideIcon } from "lucide-react"

import { Card, CardContent } from "@/components/ui/card"
import { PERMISSIONS_URL, REPO_URL, externalLinkProps } from "@/lib/links"

type ChecklistCardProps = {
  icon: LucideIcon
  title: string
  description: string
  items: Array<string>
  link: { label: string; href: string }
}

const cards: Array<ChecklistCardProps> = [
  {
    icon: ShieldCheck,
    title: "Your audio stays yours.",
    description:
      "Arlowe Audio Router processes audio locally on your Mac. Your audio is never stored or transmitted.",
    items: [
      "No audio recordings stored",
      "No microphone access required",
      "No account required",
      "Publicly available source code",
    ],
    link: { label: "Learn more", href: PERMISSIONS_URL },
  },
  {
    // Lucide's "apple" is the fruit; Lucide has no brand logos.
    icon: Apple,
    title: "Right at home on your Mac.",
    description:
      "Built natively with Swift, Arlowe Audio Router integrates seamlessly with macOS and your everyday workflow.",
    items: [
      "Native Swift application",
      "Powered by Apple Core Audio",
      "Always within reach in your menu bar",
      "Optional Raycast integration",
    ],
    link: { label: "Explore Arlowe Audio Router", href: REPO_URL },
  },
]

export function Security() {
  return (
    <section className="mx-auto max-w-6xl px-6 pb-8">
      {/* Side by side on desktop, stacked below that. Grid items stretch to
          the taller card's height, so both cards end at the same line. */}
      <div className="grid gap-4 lg:grid-cols-2">
        {cards.map((card) => (
          <ChecklistCard key={card.title} {...card} />
        ))}
      </div>
    </section>
  )
}

// White card, so the text uses the light theme colors.
function ChecklistCard({
  icon: Icon,
  title,
  description,
  items,
  link,
}: ChecklistCardProps) {
  return (
    // White card, so data-header-light: the header switches to dark text while
    // it's behind it (see useHeaderOnDark in site-header). Each card is marked,
    // not the grid, so the gap between stacked cards on phones stays dark.
    <Card data-header-light className="py-12 sm:py-16">
      {/* flex-1 + flex-col and mt-auto on the link: the link sits at the
          bottom, so it lines up across both cards even if one has more text. */}
      <CardContent className="flex flex-1 flex-col gap-10 px-6 sm:px-12">
        <div>
          <span className="flex size-12 items-center justify-center rounded-2xl bg-primary/10 text-primary">
            <Icon className="size-6" aria-hidden="true" />
          </span>

          <h2 className="mt-6 font-heading text-3xl font-semibold tracking-tight sm:text-4xl">
            {title}
          </h2>

          <p className="mt-4 text-lg text-pretty text-muted-foreground">
            {description}
          </p>
        </div>

        <ul className="flex flex-col gap-4">
          {items.map((item) => (
            <li
              key={item}
              className="flex items-center gap-3 text-base font-medium"
            >
              <span className="flex size-6 shrink-0 items-center justify-center rounded-full bg-primary/10 text-primary">
                <Check className="size-3.5" aria-hidden="true" />
              </span>
              {item}
            </li>
          ))}
        </ul>

        <a
          href={link.href}
          {...externalLinkProps(link.href)}
          className="mt-auto inline-flex items-center gap-1 self-start text-sm font-medium text-primary underline-offset-4 hover:underline"
        >
          {link.label}
          <ArrowUpRight className="size-4" aria-hidden="true" />
        </a>
      </CardContent>
    </Card>
  )
}
