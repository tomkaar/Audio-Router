import { Outlet, createFileRoute } from "@tanstack/react-router"

import { SiteFooter } from "@/components/site-footer"
import { SiteHeader } from "@/components/site-header"

// The website's own pages (the landing page) with the site header and footer. A pathless
// layout (the leading _ adds nothing to the URL), so /docs, which has its own layout in
// _docs.tsx, gets neither.
export const Route = createFileRoute("/_site")({
  component: SiteLayout,
})

function SiteLayout() {
  return (
    // .site-page gives the page its dark Barberry background (styles.css, body:has(.site-page)).
    // `contents`: the div adds no box of its own, so the layout is as if it weren't there.
    <div className="site-page contents">
      <SiteHeader />
      <Outlet />
      <SiteFooter />
    </div>
  )
}
