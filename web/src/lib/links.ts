export const REPO_URL = "https://github.com/tomkaar/Audio-Router"
export const RELEASES_URL = `${REPO_URL}/releases`
// The docs' home page.
export const DOCS_URL = "/docs"
// The docs' Permissions and Privacy page: what Arlowe Audio Router asks for and why.
export const PERMISSIONS_URL = "/docs/permissions"
export const LICENSE_URL = `${REPO_URL}/blob/main/LICENSE`
// Always the newest release. Its files are versioned (Arlowe-0.1.0.zip),
// so there's no fixed direct-download link.
export const LATEST_RELEASE_URL = `${RELEASES_URL}/latest`
// The docs' Building from Source page.
export const SETUP_URL = "/docs/building-from-source"
// GitHub issues: bug reports, feature requests and questions.
export const ISSUES_URL = `${REPO_URL}/issues`
// The docs' Socket API reference: the local JSON API, for scripts and other apps.
export const API_DOCS_URL = "/docs/api"

// Links that leave the site open in a new tab; links to the site's own pages (the docs,
// "/docs/…") open in the same one.
export function externalLinkProps(href: string) {
  return href.startsWith("/") ? {} : { target: "_blank", rel: "noopener noreferrer" }
}
