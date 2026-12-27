import { createFileRoute, Outlet } from '@tanstack/react-router';
import { RootProvider } from 'fumadocs-ui/provider/tanstack';

export const Route = createFileRoute('/_docs')({
  component: Layout,
});

function Layout() {
  return (
    <RootProvider theme={{ enabled: false }}>
      {/* .docs-root: the docs' own colors and heading font (styles.css). */}
      <div className="docs-root flex flex-col min-h-screen">
        <Outlet />
      </div>
    </RootProvider>
  );
}
