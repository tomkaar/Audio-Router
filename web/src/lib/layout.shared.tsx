import type { BaseLayoutProps } from 'fumadocs-ui/layouts/shared';
import { Download, Globe } from 'lucide-react';
import { ArloweIcon } from '@/components/arlowe-icon';
import { REPO_URL } from '@/lib/links';
import { appName, docsRoute } from './shared';

// The docs' navbar and sidebar: the app icon and name (to the docs' first page), the
// website, the downloads section on the home page, and the repository.
export function baseOptions(): BaseLayoutProps {
  return {
    themeSwitch: { mode: 'light-dark-system' },
    nav: {
      title: (
        <>
          <ArloweIcon className="size-5" />
          <span className="font-heading font-semibold">{appName}</span>
        </>
      ),
      url: docsRoute,
    },
    links: [
      { text: 'Website', url: '/', icon: <Globe /> },
      { text: 'Download', url: '/#download', icon: <Download /> },
    ],
    githubUrl: REPO_URL,
  };
}
