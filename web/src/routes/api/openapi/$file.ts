import { createFileRoute } from '@tanstack/react-router';
import { latestOpenApiVersion, loadOpenApiVersion } from '@/lib/openapi-versions';

// The socket API's OpenAPI file for an app release, from openapi/versions/:
// /api/openapi/latest.yaml (the newest release) or /api/openapi/v0.5.0.yaml.
// Offered on the Socket API page (content/docs/api/index.mdx, the <OpenApiDownload> component).
export const Route = createFileRoute('/api/openapi/$file')({
  server: {
    handlers: {
      GET: async ({ params }) => {
        const name = params.file.endsWith('.yaml') ? params.file.slice(0, -'.yaml'.length) : undefined;
        const version = name === 'latest' ? latestOpenApiVersion : name;
        const text = version ? await loadOpenApiVersion(version) : undefined;
        if (!version || text === undefined) return new Response('No such version.\n', { status: 404 });

        return new Response(text, {
          headers: {
            'Content-Type': 'application/yaml; charset=utf-8',
            // Saved as a file when clicked, named for its release even when asked for as latest.
            'Content-Disposition': `attachment; filename="arlowe-openapi-${version}.yaml"`,
            // A release's file never changes; "latest" does, with the next release.
            'Cache-Control': name === 'latest' ? 'public, max-age=3600' : 'public, max-age=86400',
          },
        });
      },
    },
  },
});
