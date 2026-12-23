import { defineDocs } from "fumadocs-mdx/macro"

// The MDX pages in content/docs. Kept apart from lib/source.ts, which is server-only now
// (it builds the API pages), so the browser can import `docsClient`.
export const docs = defineDocs({
  dir: "content/docs",
})

export const docsClient = docs.client()
