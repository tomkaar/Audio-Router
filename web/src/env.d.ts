/// <reference types="vite/client" />

interface ImportMetaEnv {
  // The site's public address, like https://example.com. See src/lib/site.ts.
  readonly VITE_SITE_URL?: string
}

interface ImportMeta {
  readonly env: ImportMetaEnv
}
