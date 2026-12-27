import { createOpenAPI } from "fumadocs-openapi/server"
import { documentWithExamples } from "@/lib/openapi-document"

// Server-only: imported by lib/source.ts.
export const openapi = createOpenAPI({
  input: {
    arlowe: () => {
      const document = documentWithExamples()
      // The public reference omits the extension host's endpoints. Release snapshots
      // still use the full socket API document.
      document.tags = document.tags.filter(
        (tag: { name: string }) => tag.name !== "browsers"
      )
      delete document.paths["/v1/browsers/{id}/commands"]
      delete document.paths["/v1/browsers/{id}/sessions"]
      return document
    },
  },
})
