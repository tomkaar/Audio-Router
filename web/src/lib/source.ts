import { loader } from "fumadocs-core/source"
import { lucideIconsPlugin } from "fumadocs-core/source/lucide-icons"
import { docsRoute } from "./shared"
import { docs } from "@/lib/collections"
import { openapi } from "@/lib/openapi"

// Server-only: the docs pages from content/docs, plus one page per tag of openapi.yaml
// under /docs/api (State and Events, Rules, …).
export const source = loader(
  {
    docs: docs.toFumadocsSource(),
    openapi: await openapi.staticSource({
      baseDir: "api",
      per: "tag",
    }),
  },
  {
    baseUrl: docsRoute,
    // `icon` in a page's frontmatter or a meta.json is a Lucide icon's name, like `Rocket`.
    plugins: [lucideIconsPlugin(), openapi.loaderPlugin()],
  },
)
