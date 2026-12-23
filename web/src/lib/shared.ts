import { REPO_URL } from './links';
import { createGetUrl } from 'fumadocs-core/source';

export const docsRoute = '/docs';

// The docs' name: the navbar, and the end of every docs page's title.
export const appName = 'Arlowe Audio Router';

/** "Edit on GitHub" for a docs page: its MDX file, by its path in content/docs. */
export function editUrl(path: string) {
  return `${REPO_URL}/blob/main/web/content/docs/${path}`;
}

/** The API pages are made from openapi.yaml, so they're edited there. */
export const openApiEditUrl = `${REPO_URL}/blob/main/web/openapi.yaml`;

// Each docs page's link preview image, drawn by routes/og/docs/$.tsx. PNG, not WebP:
// every link preview (iMessage, Slack, LinkedIn, X, …) shows PNG.
export const docsImageRoute = '/og/docs';

const getImageUrl = createGetUrl(docsImageRoute);

export function getPageImageUrl(page: { slugs: string[]; locale?: string }) {
  const segments = [...page.slugs, 'image.png'];

  return { segments, url: getImageUrl(segments, page.locale) };
}
