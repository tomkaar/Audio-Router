import { buttonVariants } from 'fumadocs-ui/components/ui/button';
import { Popover, PopoverContent, PopoverTrigger } from 'fumadocs-ui/components/ui/popover';
import { ChevronDown, Download } from 'lucide-react';
import { latestOpenApiVersion, openApiDownloadUrl, openApiVersions } from '@/lib/openapi-versions';
import { cn } from '@/lib/utils';

/**
 * The socket API's OpenAPI file, per app release (lib/openapi-versions.ts): a button for the
 * newest release, and the earlier ones in a menu beside it. Plain <a download> links, not router
 * links, so the router doesn't try to open a file as a page.
 */
export function OpenApiDownload() {
  if (!latestOpenApiVersion) {
    return (
      <p className="text-fd-muted-foreground text-sm">
        The file comes with each release, starting with the next one.
      </p>
    );
  }

  const earlier = openApiVersions.slice(1);

  return (
    <div className="not-prose flex flex-wrap items-center gap-2">
      <a
        href={openApiDownloadUrl('latest')}
        download
        className={buttonVariants({ variant: 'primary', className: 'gap-2 px-3' })}
      >
        <Download className="size-4" />
        Download {latestOpenApiVersion} (latest)
      </a>
      {earlier.length > 0 && (
        <Popover>
          <PopoverTrigger className={buttonVariants({ variant: 'secondary', className: 'gap-1.5 px-3' })}>
            Earlier versions
            <ChevronDown className="size-4" />
          </PopoverTrigger>
          <PopoverContent align="start" className="flex w-44 max-h-72 flex-col overflow-y-auto p-1">
            {earlier.map((version) => (
              <a
                key={version}
                href={openApiDownloadUrl(version)}
                download
                className={cn(
                  buttonVariants({ variant: 'ghost', className: 'justify-between gap-2 px-2' }),
                  'font-mono text-xs',
                )}
              >
                {version}
                <Download className="size-3.5 text-fd-muted-foreground" />
              </a>
            ))}
          </PopoverContent>
        </Popover>
      )}
    </div>
  );
}
