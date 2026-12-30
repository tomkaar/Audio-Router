# arlowe.app

The Arlowe Audio Router website and documentation, served at [arlowe.app](https://arlowe.app). Built with [TanStack Start](https://tanstack.com/start), [Fumadocs](https://fumadocs.vercel.app) for the docs, and [shadcn/ui](https://ui.shadcn.com) for the components.

```sh
npm install
npm run dev          # localhost:3000
npm run build
npm run typecheck    # TypeScript
npm run lint         # ESLint
npm run check        # formatting (Prettier); `npm run format` fixes it
```

## Where things live

- `content/docs/` — docs pages (MDX). Each folder's `meta.json` orders its pages in the sidebar; `docs/meta.json` sets the top-level groups.
- `src/components/` — site components (hero, features, extensions, downloads, panel tour, FAQ).
- `src/routes/` — file-based routing: `_site/*` for the marketing site, `docs/*` for the docs.
- `openapi.yaml` — the socket API's contract, rendered at `/docs/api`.
- `assets/images/` — composed site images. `public/screenshots/` — raw app screenshots used in docs and the README.
