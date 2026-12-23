import { useEffect, useState } from "react"
import { Link, useLocation } from "@tanstack/react-router"
import { ArrowDown } from "lucide-react"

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
  { label: "Extensions", hash: "extensions" },
  { label: "FAQ", hash: "faq" },
  { label: "Download", hash: "download" },
]

// The header is h-16 (64px); its text sits on the middle line, 32px from the top.
const HEADER_TEXT_LINE = 32

/**
 * True while the page behind the header's text is dark.
 *
 * Light (white) areas of a page are marked with [data-header-light]: the
 * hero's text part and the white strip behind its screenshot, the Audio
 * routing card, the two Security cards, and the FAQ band. The header is
 * "on light" when one of them covers the header's text line, and "on dark"
 * otherwise, so the default for unmarked pages is dark. A dark area on top
 * of a light one is marked with [data-header-dark], and wins.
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

export function SiteHeader() {
  const onDark = useHeaderOnDark()

  return (
    <header
      className={cn(
        "sticky top-0 z-50 w-full bg-transparent backdrop-blur-md transition-colors duration-300",
        onDark ? "text-white" : "text-foreground"
      )}
    >
      <div className="mx-auto flex h-16 max-w-6xl items-center justify-between px-6">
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
          <ul className="flex items-center gap-6 text-sm font-medium">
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
          {/* Scrolls to the Mac app's card in Downloads and pulses it, like
              the Extensions section's buttons do for theirs. On the home
              page that happens here; from any other page, the Link goes home
              to the card instead. */}
          <Button asChild>
            <Link
              to="/"
              hash={DOWNLOAD_CARD_IDS.app}
              onClick={(event) => {
                if (!document.getElementById(DOWNLOAD_CARD_IDS.app)) return
                event.preventDefault()
                void scrollToAndPulse(DOWNLOAD_CARD_IDS.app)
              }}
            >
              Download
              <ArrowDown data-icon="inline-end" />
            </Link>
          </Button>
        </nav>
      </div>
    </header>
  )
}
