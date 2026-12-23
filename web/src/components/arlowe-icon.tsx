import { useId } from "react"

import { BARBERRY } from "@/lib/barberry"
import { cn } from "@/lib/utils"

/**
 * The Arlowe Audio Router app icon: Arlowe (white) on the Barberry gradient
 * tile. Same drawing as assets/icon-app.svg at the repo root.
 * Still; the animated version is ArloweIntro (arlowe-intro.tsx). With
 * `winkOnHover`, Arlowe winks (the right eye) each time the pointer moves
 * onto the icon; the CSS is .arlowe-wink-on-hover in styles.css.
 */
export function ArloweIcon({
  winkOnHover = false,
  className,
}: {
  winkOnHover?: boolean
  className?: string
}) {
  // Unique per icon, so several icons on one page don't share gradient ids.
  const id = `arlowe-${useId()}`

  return (
    <svg
      viewBox="0 0 100 100"
      aria-hidden="true"
      className={cn(
        "shrink-0",
        winkOnHover && "arlowe-wink-on-hover",
        className
      )}
    >
      {/* The Barberry gradient (lib/barberry.ts), as in assets/icon-app.svg:
          a diagonal base, then two radial glows on top of it. */}
      <defs>
        <linearGradient
          id={`${id}-base`}
          x2="100"
          y2="100"
          gradientUnits="userSpaceOnUse"
        >
          <stop stopColor={BARBERRY.berry} />
          <stop offset=".48" stopColor={BARBERRY.plum} />
          <stop offset="1" stopColor={BARBERRY.night} />
        </linearGradient>
        <radialGradient
          id={`${id}-mulberry`}
          r="1"
          gradientUnits="userSpaceOnUse"
          gradientTransform="translate(95 5) scale(100.762716)"
        >
          <stop stopColor={BARBERRY.mulberry} />
          <stop offset="1" stopColor={BARBERRY.mulberry} stopOpacity="0" />
        </radialGradient>
        <radialGradient
          id={`${id}-crimson`}
          r="1"
          gradientUnits="userSpaceOnUse"
          gradientTransform="translate(10 20) scale(89.095454 79.195959)"
        >
          <stop stopColor={BARBERRY.crimson} />
          <stop offset="1" stopColor={BARBERRY.crimson} stopOpacity="0" />
        </radialGradient>
      </defs>
      {/* 22.5% corners, like the app icon's. */}
      {["base", "mulberry", "crimson"].map((layer) => (
        <rect
          key={layer}
          width="100"
          height="100"
          rx="22.5"
          fill={`url(#${id}-${layer})`}
        />
      ))}
      {/* Arlowe is drawn on a 24-unit grid, placed and scaled like the app
          icon's. */}
      <g transform="translate(14 10) scale(3)" fill="white">
        <g fill="none" stroke="white" strokeWidth="1.9" strokeLinecap="round">
          <path d="M12 5.5V6" />
          <path d="M12 6Q12 9 8 12Q5 14 5 18" />
          <path d="M12 6Q12 9 16 12Q19 14 19 18" />
        </g>
        <rect x="3" y="15" width="4" height="6" rx="1.5" />
        <rect x="17" y="15" width="4" height="6" rx="1.5" />
        <circle cx="9.5" cy="16.5" r="1.1" />
        <circle className="arlowe-right-eye" cx="14.5" cy="16.5" r="1.1" />
      </g>
    </svg>
  )
}
