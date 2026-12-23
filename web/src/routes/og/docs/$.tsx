import { createFileRoute } from '@tanstack/react-router';
import { generateOGImage } from 'fumadocs-ui/og/takumi';
// The app icon (assets/icon-app.svg at the repo root) as a data URL, built in by Vite.
// Not <ArloweIcon>: Takumi draws JSX without React, so that component's useId fails.
import iconUrl from '../../../../../assets/icon-app.svg?inline';
import { source } from '@/lib/source';
import { appName } from '@/lib/shared';

// The link preview image of a docs page (og:image, set in routes/_docs/docs/$.tsx):
// /og/docs/routing-an-app/image.png. Drawn on request by Takumi: the page's title and
// description, the app icon and name, in Barberry colors.
export const Route = createFileRoute('/og/docs/$')({
  server: {
    handlers: {
      GET: async ({ params }) => {
        const slugs = params._splat?.split('/') ?? [];
        // The last segment is the file name (image.png); the rest names the page.
        const page = source.getPage(slugs.slice(0, -1));
        if (!page) return new Response(undefined, { status: 404 });

        return generateOGImage({
          title: page.data.title,
          description: page.data.description,
          site: appName,
          icon: <img src={iconUrl} width={56} height={56} alt="" />,
          // Barberry crimson, translucent, for the lines; rose-300 for the name, as in the docs.
          primaryColor: 'rgba(183, 68, 84, 0.45)',
          primaryTextColor: '#fda4af',
          format: 'png',
        });
      },
    },
  },
});
