import { createFileRoute } from "@tanstack/react-router"
import { handleMockRequest } from "@/lib/arlowe-mock"

// The API reference's playground sends its requests here (openapi.yaml's server is
// /api/mock): /api/mock/v1/state answers as GET /v1/state would on the user's Mac.
const PREFIX = "/api/mock"
// Match the native API's request-body limit.
const MAX_BODY_BYTES = 64 * 1024
const MOCK_HEADERS = { "X-Arlowe-Mock": "sample answer, not from your Mac" }

async function readMockBody(request: Request): Promise<string | null> {
  const length = request.headers.get("content-length")
  if (length && /^\d+$/.test(length) && Number(length) > MAX_BODY_BYTES) {
    return null
  }

  const reader = request.body?.getReader()
  if (!reader) return ""

  const decoder = new TextDecoder()
  let bytes = 0
  let body = ""
  try {
    while (true) {
      const { done, value } = await reader.read()
      if (done) return body + decoder.decode()

      // Check the actual bytes so chunked uploads have the same limit.
      bytes += value.byteLength
      if (bytes > MAX_BODY_BYTES) return null
      body += decoder.decode(value, { stream: true })
    }
  } finally {
    // Let the server finish the response without destroying its connection.
    reader.releaseLock()
  }
}

async function handle({ request }: { request: Request }) {
  const url = new URL(request.url)
  const path = url.pathname.slice(PREFIX.length) || "/"
  const body =
    request.method === "GET" || request.method === "HEAD"
      ? undefined
      : await readMockBody(request)
  if (body === null) {
    return Response.json(
      {
        error: {
          code: "body_too_large",
          message: `Request body exceeds ${MAX_BODY_BYTES} bytes`,
        },
      },
      { status: 413, headers: MOCK_HEADERS }
    )
  }

  const answer = handleMockRequest(request.method, path, body, url.searchParams)
  return new Response(answer.body ?? null, {
    status: answer.status,
    headers: { ...answer.headers, ...MOCK_HEADERS },
  })
}

export const Route = createFileRoute("/api/mock/$")({
  server: {
    handlers: {
      GET: handle,
      PUT: handle,
      POST: handle,
      DELETE: handle,
      PATCH: handle,
    },
  },
})
