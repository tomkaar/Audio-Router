// The socket API's OpenAPI file for each app release, as `pnpm run openapi:snapshot` froze it
// (openapi/versions/v0.5.0.yaml, …). Safe in the browser: only the names are read there; a
// file's text is loaded on demand, by the download route (routes/api/openapi/$file.ts).
const files = import.meta.glob<string>("../../openapi/versions/v*.yaml", {
  query: "?raw",
  import: "default",
})

const byVersion = new Map(
  Object.entries(files).map(([path, load]) => [path.slice(path.lastIndexOf("/") + 1, -".yaml".length), load]),
)

function compareVersions(a: string, b: string): number {
  const [x, y] = [a, b].map((v) => v.slice(1).split(".").map(Number))
  return x[0] - y[0] || x[1] - y[1] || x[2] - y[2]
}

/** The releases that have a file, newest first: ["v0.6.0", "v0.5.0"]. Empty until the first snapshot. */
export const openApiVersions = [...byVersion.keys()].sort((a, b) => compareVersions(b, a))

export const latestOpenApiVersion: string | undefined = openApiVersions[0]

/** Where a release's file downloads from: "latest" or a version like "v0.5.0". */
export function openApiDownloadUrl(version: "latest" | (string & {})): string {
  return `/api/openapi/${version}.yaml`
}

/** A release's file, or undefined when there's none. */
export async function loadOpenApiVersion(version: string): Promise<string | undefined> {
  return byVersion.get(version)?.()
}
