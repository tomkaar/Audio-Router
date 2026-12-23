import { loader } from "fumadocs-core/source"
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
    plugins: [openapi.loaderPlugin()],
  },
)
