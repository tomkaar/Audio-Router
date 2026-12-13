import { Widget } from "@raycast/api";

/**
 * Step 1 test widget: proves Raycast finds, runs and shows a widget from this extension. It talks to nothing yet;
 * the time it was drawn shows whether Raycast re-runs it (while visible, and at the manifest interval while hidden).
 * Step 2 replaces it with the output levels as gauges.
 */
export default function OutputLevels() {
  const drawnAt = new Date().toLocaleTimeString();
  return <Widget.Status isLoading={false} title="Audio Router widget works" subtitle={`Drawn at ${drawnAt}`} />;
}
