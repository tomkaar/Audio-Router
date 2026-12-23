"use client"
import { createOpenAPIPage } from "fumadocs-openapi/ui"
import {
  createCodeUsageGeneratorRegistry,
  type CodeUsageGenerator,
} from "fumadocs-openapi/requests/generators"

// The code samples on the API pages, written to work against the real app: its socket,
// not the site's mock (openapi.yaml's server), so they can be copied into a terminal.
const SOCKET = "~/Library/Application Support/Arlowe/ctl.sock"

// "/api/mock/v1/rules/com.apple.Music" (or a full URL) → "/v1/rules/com.apple.Music"
function apiPath(url: string): string {
  const at = url.indexOf("/v1/")
  return at >= 0 ? url.slice(at) : url
}

const shellQuote = (s: string) => `'${s.replaceAll("'", `'\\''`)}'`

const curl: CodeUsageGenerator = {
  label: "curl",
  lang: "bash",
  generate(data) {
    const method = data.method.toUpperCase()
    const lines = [`S=${SOCKET.replace(" ", "\\ ")}`]
    const call = [`curl -s --unix-socket "$S"`]
    if (method !== "GET") call.push(`-X ${method}`)
    if (data.body !== undefined) {
      call.push(`-H 'Content-Type: application/json'`)
      call.push(`-d ${shellQuote(JSON.stringify(data.body))}`)
    }
    call.push(shellQuote(`http://localhost${apiPath(data.url)}`))
    lines.push(call.join(" \\\n  "))
    return lines.join("\n")
  },
}

const node: CodeUsageGenerator = {
  label: "Node.js",
  lang: "js",
  generate(data) {
    const method = data.method.toUpperCase()
    const body = data.body === undefined ? undefined : JSON.stringify(data.body)
    return [
      `import http from "node:http"`,
      `import os from "node:os"`,
      ``,
      `const socketPath = \`\${os.homedir()}/Library/Application Support/Arlowe/ctl.sock\``,
      body === undefined ? null : `const body = ${JSON.stringify(body)}`,
      `const request = http.request(`,
      `  {`,
      `    socketPath,`,
      `    path: ${JSON.stringify(apiPath(data.url))},`,
      `    method: "${method}",`,
      body === undefined
        ? null
        : `    headers: { "Content-Type": "application/json", "Content-Length": Buffer.byteLength(body) },`,
      `  },`,
      `  (response) => {`,
      `    let text = ""`,
      `    response.on("data", (chunk) => (text += chunk))`,
      `    response.on("end", () => console.log(response.statusCode, text))`,
      `  },`,
      `)`,
      body === undefined ? `request.end()` : `request.end(body)`,
    ]
      .filter((line) => line !== null)
      .join("\n")
  },
}

const codeUsages = createCodeUsageGeneratorRegistry()
codeUsages.add("curl", curl)
codeUsages.add("node", node)

export const OpenAPIPage = createOpenAPIPage({ codeUsages })
