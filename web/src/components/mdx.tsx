import defaultMdxComponents from 'fumadocs-ui/mdx';
import { Step, Steps } from 'fumadocs-ui/components/steps';
import { Tab, Tabs } from 'fumadocs-ui/components/tabs';
import type { MDXComponents } from 'mdx/types';
import { CliCommand, ExampleRequest, ExampleResponse } from '@/components/cli-command';
import { ExampleInvocation, MCPTool } from '@/components/mcp-tool';
import { MCPToolPage } from '@/components/mcp-tool-page';
import { ArchitectureDiagram } from '@/components/mdx/architecture-diagram';
import { DocsGenerationDiagram } from '@/components/mdx/docs-generation-diagram';
import { Mermaid } from '@/components/mdx/mermaid';
import { OpenApiDownload } from '@/components/mdx/openapi-download';
import { Scenario } from '@/components/mdx/scenario';

// The components the pages in content/docs can use without importing them.
// Tabs: the Panel | Raycast | Terminal ways to do one task. Steps: numbered procedures.
// Mermaid: diagrams (How It Works). OpenApiDownload: the API file per release (Socket API).
export function getMDXComponents(components?: MDXComponents) {
  return {
    ...defaultMdxComponents,
    ArchitectureDiagram,
    CliCommand,
    DocsGenerationDiagram,
    ExampleRequest,
    ExampleResponse,
    MCPTool,
    MCPToolPage,
    ExampleInvocation,
    OpenApiDownload,
    Mermaid,
    Scenario,
    Step,
    Steps,
    Tab,
    Tabs,
    ...components,
  } satisfies MDXComponents;
}

export const useMDXComponents = getMDXComponents;

declare global {
  type MDXProvidedComponents = ReturnType<typeof getMDXComponents>;
}
