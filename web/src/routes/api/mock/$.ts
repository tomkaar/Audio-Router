import { createFileRoute } from "@tanstack/react-router"
import { handleMockRequest } from "@/lib/arlowe-mock"

// The API reference's playground sends its requests here (openapi.yaml's server is
// /api/mock): /api/mock/v1/state answers as GET /v1/state would on the user's Mac.
const PREFIX = "/api/mock"

async function handle({ request }: { request: Request }) {
  const url = new URL(request.url)
  const path = url.pathname.slice(PREFIX.length) || "/"
  const body = request.method === "GET" || request.method === "HEAD" ? undefined : await request.text()
  const answer = handleMockRequest(request.method, path, body, url.searchParams)
  return new Response(answer.body ?? null, {
    status: answer.status,
    headers: { ...answer.headers, "X-Arlowe-Mock": "sample answer, not from your Mac" },
  })
}

export const Route = createFileRoute("/api/mock/$")({
  server: {
    handlers: { GET: handle, PUT: handle, POST: handle, DELETE: handle, PATCH: handle },
  },
})
