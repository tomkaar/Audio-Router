import { createFileRoute, notFound } from '@tanstack/react-router';
import { createServerFn } from '@tanstack/react-start';
import { docsClient } from '@/lib/collections';
import { source } from '@/lib/source';
import { DocsBody, DocsDescription, DocsPage, DocsTitle, EditOnGitHub } from 'fumadocs-ui/layouts/docs/page';
import { Suspense, use } from 'react';
import { useMDXComponents } from '@/components/mdx';
import { OpenAPIPage } from '@/components/api-page';
import { appName, editUrl, getPageImageUrl, openApiEditUrl } from '@/lib/shared';
import { SITE_URL } from '@/lib/site';

export const Route = createFileRoute('/_docs/docs/$')({
  component: Page,
  loader: async ({ params }) => {
    const data = await serverLoader({
      data: {
        slugs: params._splat?.split('/') ?? [],
      },
    });
    if (data.type === 'docs') await docsClient.getPage(data.path)?.preload();
    return data;
  },
  // The browser tab and link previews: "Routing an App · Arlowe Audio Router", and the
  // page's own preview image (routes/og/docs/$.tsx) in place of the site's.
  head: ({ loaderData, params }) => {
    if (!loaderData) return {};
    const title =
      loaderData.title === appName ? `${appName} Docs` : `${loaderData.title} · ${appName}`;
    const description = loaderData.description;
    const slugs = params._splat?.split('/').filter(Boolean) ?? [];
    const image = `${SITE_URL ?? ''}${getPageImageUrl({ slugs }).url}`;
    return {
      meta: [
        { title },
        { property: 'og:title', content: title },
        { name: 'twitter:title', content: title },
        { property: 'og:image', content: image },
        { property: 'og:image:alt', content: title },
        { name: 'twitter:image', content: image },
        { name: 'twitter:image:alt', content: title },
        ...(description
          ? [
              { name: 'description', content: description },
              { property: 'og:description', content: description },
              { name: 'twitter:description', content: description },
            ]
          : []),
      ],
    };
  },
});

// Two kinds of page: MDX from content/docs, and the API pages built from openapi.yaml.
const serverLoader = createServerFn({
  method: 'GET',
})
  .validator((params: { slugs: string[] }) => params)
  .handler(async ({ data: { slugs } }) => {
    const page = source.getPage(slugs);
    if (!page) throw notFound();

    if (page.type === 'openapi') {
      return {
        type: 'openapi' as const,
        title: page.data.title,
        description: page.data.description,
        props: page.data.getOpenAPIPageProps(),
      };
    }

    return {
      type: 'docs' as const,
      path: page.path,
      title: page.data.title,
      description: page.data.description,
    };
  });

function Content({
  path,
  title,
  description,
}: {
  path: string;
  title: string;
  description?: string;
}) {
  const page = docsClient.getPage(path);
  if (!page) throw new Error(`unknown page: ${path}`);

  const { toc } = use(page.load());
  const MDX = page.body;

  return (
    <DocsPage toc={toc}>
      <DocsTitle>{title}</DocsTitle>
      <DocsDescription>{description}</DocsDescription>
      <DocsBody>
        <MDX components={useMDXComponents()} />
      </DocsBody>
      <EditOnGitHub href={editUrl(path)} />
    </DocsPage>
  );
}

function Page() {
  const data = Route.useLoaderData();

  if (data.type === 'openapi') {
    return (
      <DocsPage full>
        <DocsTitle>{data.title}</DocsTitle>
        <DocsDescription>{data.description}</DocsDescription>
        <DocsBody>
          <OpenAPIPage {...data.props} />
        </DocsBody>
        <EditOnGitHub href={openApiEditUrl} />
      </DocsPage>
    );
  }

  return (
    <Suspense>
      <Content {...data} />
    </Suspense>
  );
}
