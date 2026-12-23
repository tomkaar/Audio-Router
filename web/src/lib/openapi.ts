import { createOpenAPI } from "fumadocs-openapi/server"
import { documentWithExamples } from "@/lib/openapi-document"

// Server-only: imported by lib/source.ts.
export const openapi = createOpenAPI({
  input: { arlowe: async () => documentWithExamples() },
})
