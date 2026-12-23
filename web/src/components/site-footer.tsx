import {
  DOCS_URL,
  LICENSE_URL,
  PERMISSIONS_URL,
  externalLinkProps,
  RELEASES_URL,
  REPO_URL,
} from "@/lib/links"
import { ArloweIcon } from "@/components/arlowe-icon"

const links = [
  { label: "Download", href: RELEASES_URL },
  { label: "Docs", href: DOCS_URL },
  { label: "GitHub", href: REPO_URL },
  { label: "Permissions", href: PERMISSIONS_URL },
  { label: "License", href: LICENSE_URL },
]

// Rendered by the site layout (routes/_site.tsx): every page but the docs, which
// have their own layout. Dark, on
// the page background, so the text is white (inherited from <body>).
export function SiteFooter() {
  return (
    <footer className="mx-auto max-w-6xl px-6 py-12">
      <div className="flex flex-col gap-8 md:flex-row md:items-center md:justify-between">
        <div>
          <div className="flex items-center gap-2.5">
            <ArloweIcon className="size-8" />
            <span className="font-heading text-lg font-semibold">
              Arlowe{" "}
              <span className="font-normal opacity-75">Audio Router</span>
            </span>
          </div>
          <p className="mt-3 text-sm text-white/70">
            Per-app audio routing for your Mac, from the menu bar.
          </p>
        </div>

        <nav aria-label="Footer">
          <ul className="flex flex-wrap gap-x-6 gap-y-2 text-sm">
            {links.map((link) => (
              <li key={link.label}>
                <a
                  href={link.href}
                  {...externalLinkProps(link.href)}
                  className="text-white/70 transition-colors hover:text-white"
                >
                  {link.label}
                </a>
              </li>
            ))}
          </ul>
        </nav>
      </div>

      <div className="mt-10 flex flex-col gap-2 border-t border-white/10 pt-6 text-xs text-white/50 sm:flex-row sm:justify-between">
        <p>© 2026 Tommy Kärnström · MIT License</p>
        <p>Arlowe Audio Router is not affiliated with Apple or Raycast.</p>
      </div>
    </footer>
  )
}
