// The OpenAPI document as the site and the downloads use it. No Fumadocs imports, so
// scripts/snapshot-openapi.mjs can load it outside the site (through Vite, for ?raw and @/).
import { parse, stringify } from "yaml"
// Bundled into the build as text, so the server never reads the file at runtime.
import spec from "../../openapi.yaml?raw"
import { handleMockRequest } from "@/lib/arlowe-mock"
import { REPO_URL } from "@/lib/links"

type Json = Record<string, any>

const METHODS = ["get", "put", "post", "delete", "patch"]

/**
 * The OpenAPI document, with each operation's response example filled in by asking the
 * mock (lib/arlowe-mock.ts) the operation's own example request. So the reference shows
 * exactly what the playground answers.
 */
export function documentWithExamples(): Json {
  const doc = parse(spec) as Json
  const sharedParameters = doc.components?.parameters ?? {}
  const resolve = (p: Json): Json =>
    typeof p.$ref === "string" ? sharedParameters[p.$ref.split("/").pop()!] : p

  for (const [path, item] of Object.entries<Json>(doc.paths)) {
    for (const method of METHODS) {
      const operation: Json | undefined = item[method]
      if (!operation) continue

      const parameters = [...(item.parameters ?? []), ...(operation.parameters ?? [])].map(resolve)
      let examplePath = path
      const query = new URLSearchParams()
      for (const p of parameters) {
        if (p.in === "path") examplePath = examplePath.replace(`{${p.name}}`, encodeURIComponent(String(p.example)))
        if (p.in === "query" && p.example !== undefined) query.set(p.name, String(p.example))
      }
      const body = operation.requestBody?.content?.["application/json"]?.example
      const answer = handleMockRequest(
        method.toUpperCase(),
        examplePath,
        body === undefined ? undefined : JSON.stringify(body),
        query,
      )

      // Only responses written out here; shared ones ($ref, the errors) keep their own example.
      const response: Json | undefined = operation.responses?.[String(answer.status)]
      if (!response?.content || !answer.body) continue
      const [mediaType, content] = Object.entries<Json>(response.content)[0]
      content.example = mediaType === "application/json" ? JSON.parse(answer.body) : answer.body
    }
  }
  return doc
}

/**
 * The file people download, for one app release: the same document, response examples
 * included, but aimed at your Mac instead of the site's mock. Not served from here: frozen
 * per release by `npm run openapi:snapshot` (scripts/snapshot-openapi.mjs) into
 * openapi/versions/, and served from there (routes/api/openapi/$file.ts), so an old release's
 * file keeps the answers that release gave.
 */
export function downloadableDocument(version: string): string {
  const doc = documentWithExamples()
  doc.servers = [
    {
      url: "http://localhost",
      description:
        "Your Mac, over the Unix socket ~/Library/Application Support/Arlowe/ctl.sock (not a TCP port)",
    },
  ]
  return [
    `# Arlowe Audio Router ${version}: its socket API, from ${REPO_URL} (web/openapi.yaml).`,
    "# The API is served over a Unix socket, not a TCP port: send requests with a client that",
    "# can open one, such as curl --unix-socket or Node's http.request({ socketPath }).",
    stringify(doc, { lineWidth: 0 }),
  ].join("\n")
}
