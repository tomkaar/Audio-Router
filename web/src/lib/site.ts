// What search engines and link previews (iMessage, Slack, X, …) show for the
// site. Used by the <head> tags in routes/__root.tsx and routes/index.tsx.

export const SITE_NAME = "Arlowe Audio Router"

// The home page's title: the browser tab and the search result's headline.
export const SITE_TITLE =
  "Arlowe Audio Router: Per-app audio routing for your Mac"

// The search result's snippet and the link preview's text. Under about 155
// characters, so search results don't cut it off.
export const SITE_DESCRIPTION =
  "Free, open-source macOS menu bar app that gives every app its own audio output and volume. Send music to your speakers and calls to your headphones."

// The site's public address, without a trailing slash, from VITE_SITE_URL at
// build time (VITE_SITE_URL=https://example.com pnpm run build). Link previews
// and the canonical link need full addresses: while it's unset, the canonical
// link and og:url are left out, and the preview image uses a relative path.
export const SITE_URL = import.meta.env.VITE_SITE_URL?.replace(/\/+$/, "")

// The link preview image, 1200 × 630: public/og-image.png.
export const OG_IMAGE = {
  url: `${SITE_URL ?? ""}/og-image.png`,
  width: 1200,
  height: 630,
  alt: "Arlowe Audio Router. Meet your little audio companion. The menu bar panel shows Spotify and Podcasts in Currently Playing.",
}
