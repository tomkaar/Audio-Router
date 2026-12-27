import { useEffect, useState } from "react"
import { Link, useHydrated, useLocation } from "@tanstack/react-router"
import { useTheme } from "fumadocs-ui/provider/base"
import { ArrowDown, Monitor, Moon, Sun } from "lucide-react"

import { ArloweIcon } from "@/components/arlowe-icon"
import { DOWNLOAD_CARD_IDS } from "@/components/downloads"
import { Button } from "@/components/ui/button"
import { GithubIcon } from "@/components/github-icon"
import { REPO_URL } from "@/lib/links"
import { scrollToAndPulse } from "@/lib/scroll-to-and-pulse"
import { cn } from "@/lib/utils"

// Each hash is the id of a section on the home page.
const sectionLinks = [
  { label: "Features", hash: "features" }, // the hero's panel tour
  { label: "Raycast", hash: "raycast" },
  { label: "FAQ", hash: "faq" },
  { label: "Download", hash: "download" },
]

// The header is h-16 (64px); its text sits on the middle line, 32px from the top.
const HEADER_TEXT_LINE = 32

/**
 * True while the header should use white text over the Barberry gradient.
 *
 * Surfaces marked with [data-header-light] use the theme's foreground color.
 * [data-header-dark] takes priority for the panel tour over the hero strip.
 *
 * Checked on scroll and resize, at most once per animation frame
 * (requestAnimationFrame), which is a few getBoundingClientRect calls.
 */
function useHeaderOnDark() {
  const pathname = useLocation({ select: (location) => location.pathname })
  const [onDark, setOnDark] = useState(false)

  useEffect(() => {
    let frame = 0

    const update = () => {
      frame = 0
      const underHeader = (selector: string) =>
        Array.from(document.querySelectorAll(selector)).some((element) => {
          const rect = element.getBoundingClientRect()
          return rect.top <= HEADER_TEXT_LINE && rect.bottom > HEADER_TEXT_LINE
        })
      // A dark area wins: it can sit on top of a light one, like the hero's
      // dark panel tour card over its white strip.
      setOnDark(
        underHeader("[data-header-dark]") || !underHeader("[data-header-light]")
      )
    }
    const schedule = () => {
      if (!frame) frame = requestAnimationFrame(update)
    }

    update()
    window.addEventListener("scroll", schedule, { passive: true })
    window.addEventListener("resize", schedule)
    return () => {
      window.removeEventListener("scroll", schedule)
      window.removeEventListener("resize", schedule)
      cancelAnimationFrame(frame)
    }
    // The header lives in the site layout (routes/_site.tsx) and stays mounted across pages,
    // so check again for the new page's light areas whenever the page changes.
  }, [pathname])

  return onDark
}

const appearances = {
  light: { label: "Light", icon: Sun, next: "dark" },
  dark: { label: "Dark", icon: Moon, next: "system" },
  system: { label: "System", icon: Monitor, next: "light" },
} as const

function AppearanceButton() {
  const { theme, setTheme } = useTheme()
  const hydrated = useHydrated()
  const appearance =
    hydrated && (theme === "light" || theme === "dark") ? theme : "system"
  const { label, icon: Icon, next } = appearances[appearance]
  const buttonLabel = `${label} appearance. Switch to ${appearances[next].label}.`

  return (
    <Button
      type="button"
      variant="secondary"
      size="icon"
      disabled={!hydrated}
      aria-label={buttonLabel}
      title={buttonLabel}
      onClick={() => setTheme(next)}
    >
      <Icon aria-hidden="true" />
    </Button>
  )
}

export function SiteHeader() {
  const onDark = useHeaderOnDark()

  return (
    <header
      className={cn(
        "sticky top-0 z-50 w-full bg-transparent backdrop-blur-md transition-colors duration-300",
        onDark ? "text-white" : "text-foreground"
      )}
    >
      <div className="mx-auto flex h-16 max-w-6xl items-center justify-between px-4 sm:px-6">
        {/* A still icon that winks on hover: the hero's large Arlowe is the
            one that paints itself in (arlowe-intro.tsx). The name is one
            line from sm up; on phones, where there's no room beside the
            buttons, "Audio Router" goes small under "Arlowe". */}
        <Link to="/" className="flex items-center gap-2.5">
          <ArloweIcon winkOnHover className="size-8" />
          <span className="flex flex-col font-heading sm:flex-row sm:items-baseline sm:gap-1.5">
            <span className="text-lg leading-tight font-semibold">Arlowe</span>
            <span className="text-xs leading-tight opacity-75 sm:text-lg">
              Audio Router
            </span>
          </span>
        </Link>

        {/* Section links. Link to="/" with a hash: on the home page it just
            scrolls (smoothly, see html in styles.css); from another page it
            goes home first. Hidden on phones, where there's no room. They use
            the header's current text color (dark or white), dimmed until
            hovered. Docs comes last: a page of its own, not a section. */}
        <nav aria-label="Sections" className="hidden md:block">
          <ul className="flex items-center gap-3 text-sm font-medium lg:gap-6">
            {sectionLinks.map((link) => (
              <li key={link.hash}>
                <Link
                  to="/"
                  hash={link.hash}
                  className="opacity-75 transition-opacity hover:opacity-100"
                >
                  {link.label}
                </Link>
              </li>
            ))}
            <li>
              <Link
                to="/docs/$"
                params={{ _splat: "" }}
                className="opacity-75 transition-opacity hover:opacity-100"
              >
                Docs
              </Link>
            </li>
          </ul>
        </nav>

        <nav className="flex items-center gap-2">
          {/* Phones only: the Sections row above, with its Docs link, is
              hidden there. Same look as those links. */}
          <Link
            to="/docs/$"
            params={{ _splat: "" }}
            className="mr-1 text-sm font-medium opacity-75 transition-opacity hover:opacity-100 md:hidden"
          >
            Docs
          </Link>
          <Button asChild variant="secondary" size="icon">
            <a
              href={REPO_URL}
              target="_blank"
              rel="noopener noreferrer"
              aria-label="Arlowe Audio Router on GitHub"
            >
              <GithubIcon />
            </a>
          </Button>
          <AppearanceButton />
          {/* On the home page this scrolls to the Mac app card and pulses it.
              From other site pages the link goes straight to the card. */}
          <Button
            asChild
            className="max-[400px]:size-9 max-[400px]:has-data-[icon=inline-end]:p-0"
          >
            <Link
              to="/"
              hash={DOWNLOAD_CARD_IDS.app}
              onClick={(event) => {
                if (!document.getElementById(DOWNLOAD_CARD_IDS.app)) return
                event.preventDefault()
                void scrollToAndPulse(DOWNLOAD_CARD_IDS.app)
              }}
            >
              <span className="max-[400px]:sr-only">Download</span>
              <ArrowDown data-icon="inline-end" />
            </Link>
          </Button>
        </nav>
      </div>
    </header>
  )
}
