import { createFileRoute } from "@tanstack/react-router"

import { AudioRouting } from "@/components/audio-routing"
import { CompatibleApps } from "@/components/compatible-apps"
import { Downloads } from "@/components/downloads"
import { Extensions } from "@/components/extensions"
import { Faq } from "@/components/faq"
import { Hero } from "@/components/hero"
// import { RaycastIntegration } from "@/components/raycast-integration"
import { Security } from "@/components/security"
import { LATEST_RELEASE_URL, LICENSE_URL, REPO_URL } from "@/lib/links"
import {
  OG_IMAGE,
  SITE_DESCRIPTION,
  SITE_NAME,
  SITE_TITLE,
  SITE_URL,
} from "@/lib/site"

export const Route = createFileRoute("/_site/")({
  head: () => ({
    meta: [
      { title: SITE_TITLE },
      { name: "description", content: SITE_DESCRIPTION },
      { property: "og:title", content: SITE_TITLE },
      { property: "og:description", content: SITE_DESCRIPTION },
      { name: "twitter:title", content: SITE_TITLE },
      { name: "twitter:description", content: SITE_DESCRIPTION },
      ...(SITE_URL ? [{ property: "og:url", content: `${SITE_URL}/` }] : []),

      // Structured data: tells search engines this page is about a free
      // macOS app (schema.org SoftwareApplication).
      {
        "script:ld+json": {
          "@context": "https://schema.org",
          "@type": "SoftwareApplication",
          name: SITE_NAME,
          description: SITE_DESCRIPTION,
          applicationCategory: "UtilitiesApplication",
          operatingSystem: "macOS 26 or later",
          offers: { "@type": "Offer", price: "0", priceCurrency: "USD" },
          downloadUrl: LATEST_RELEASE_URL,
          license: LICENSE_URL,
          sameAs: [REPO_URL],
          image: OG_IMAGE.url,
          ...(SITE_URL ? { url: `${SITE_URL}/` } : {}),
        },
      },
    ],
    links: SITE_URL ? [{ rel: "canonical", href: `${SITE_URL}/` }] : [],
  }),
  component: App,
})

function App() {
  return (
    <main>
      <Hero />
      <CompatibleApps />
      <AudioRouting />
      {/* <Features /> */}
      <Security />
      {/* <RaycastIntegration /> */}
      <Extensions />
      <Faq />
      <Downloads />
    </main>
  )
}
