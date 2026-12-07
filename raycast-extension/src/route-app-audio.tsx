import { Application, Color, getApplications, Icon, Image, List } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { useMemo, useState } from "react";

import { App, getState, Rule, RuleStatus } from "./api";

/**
 * Route App Audio: one list with three sections.
 *
 *   Saved Rules    every rule, with its device and status
 *   Playing Now    apps making sound that have no rule yet
 *   Applications   every installed app, only while searching (otherwise it would be hundreds of rows)
 *
 * The helper is the source of truth: this command keeps no state of its own. `useCachedPromise` shows the last known
 * state the moment the command opens (Raycast caches it between runs), then refreshes in the background.
 */
export default function Command() {
  const [searchText, setSearchText] = useState("");
  const { data: state, isLoading: stateLoading } = useCachedPromise(getState, [], { keepPreviousData: true });
  const { data: installed, isLoading: appsLoading } = useCachedPromise(installedApplications);

  // Icons and fallback names come from the installed apps, looked up by bundle ID (case-insensitive, like macOS).
  const appsByBundleId = useMemo(
    () => new Map((installed ?? []).map((app) => [app.bundleId!.toLowerCase(), app])),
    [installed],
  );
  const iconFor = (bundleId: string): Image.ImageLike => {
    const app = appsByBundleId.get(bundleId.toLowerCase());
    return app ? { fileIcon: app.path } : Icon.AppWindow;
  };

  const rules = state?.rules ?? [];
  const ruled = new Set(rules.map((rule) => rule.bundleId.toLowerCase()));
  const playing = (state?.apps ?? []).filter((app) => app.isPlaying && !ruled.has(app.bundleId.toLowerCase()));
  const shown = new Set([...ruled, ...playing.map((app) => app.bundleId.toLowerCase())]);
  const others = searchText ? (installed ?? []).filter((app) => !shown.has(app.bundleId!.toLowerCase())) : [];

  return (
    <List
      isLoading={stateLoading || appsLoading}
      searchBarPlaceholder="Search apps…"
      onSearchTextChange={setSearchText}
      // Setting onSearchTextChange turns Raycast's own filtering off unless asked for; we only want to know
      // *whether* there's a search, Raycast still does the matching.
      filtering={{ keepSectionOrder: true }}
    >
      <List.Section title="Saved Rules">
        {rules.map((rule) => (
          <RuleItem key={rule.bundleId} rule={rule} icon={iconFor(rule.bundleId)} />
        ))}
      </List.Section>

      <List.Section title="Playing Now">
        {playing.map((app) => (
          <PlayingItem key={app.bundleId} app={app} icon={iconFor(app.bundleId)} />
        ))}
      </List.Section>

      <List.Section title="Applications">
        {others.map((app) => (
          <List.Item
            key={app.bundleId}
            icon={{ fileIcon: app.path }}
            title={app.localizedName ?? app.name}
            keywords={[app.bundleId!]}
          />
        ))}
      </List.Section>
    </List>
  );
}

function RuleItem({ rule, icon }: { rule: Rule; icon: Image.ImageLike }) {
  const status = statusTag(rule.status);
  return (
    <List.Item
      icon={icon}
      title={rule.appName ?? rule.bundleId}
      keywords={[rule.bundleId]}
      accessories={[
        { icon: Icon.Speaker, text: rule.deviceName ?? "Disconnected device" },
        { tag: { value: status.label, color: status.color }, tooltip: rule.error ?? status.tooltip },
      ]}
    />
  );
}

function PlayingItem({ app, icon }: { app: App; icon: Image.ImageLike }) {
  return (
    <List.Item
      icon={icon}
      title={app.name}
      keywords={[app.bundleId]}
      accessories={[{ icon: Icon.Play, tooltip: "Playing on the system default output" }]}
    />
  );
}

/** How each rule status looks: docs/api.md ▸ Rule status. */
function statusTag(status: RuleStatus): { label: string; color: Color; tooltip: string } {
  switch (status) {
    case "active":
      return { label: "Active", color: Color.Green, tooltip: "Playing on this device" };
    case "waiting-for-app":
      return { label: "Waiting for App", color: Color.SecondaryText, tooltip: "Routes as soon as the app starts" };
    case "device-missing":
      return { label: "Device Missing", color: Color.Orange, tooltip: "On the default output until it reconnects" };
    case "no-permission":
      return { label: "No Permission", color: Color.Red, tooltip: "System Audio Recording isn't granted" };
    case "error":
      return { label: "Error", color: Color.Red, tooltip: "Couldn't route; retried on the next change" };
    case "pending":
      return { label: "Pending", color: Color.SecondaryText, tooltip: "Not evaluated yet" };
  }
}

/** Installed apps that have a bundle ID (the only kind a rule can name), sorted by name. */
async function installedApplications(): Promise<Application[]> {
  const apps = await getApplications();
  return apps
    .filter((app) => app.bundleId)
    .sort((a, b) => (a.localizedName ?? a.name).localeCompare(b.localizedName ?? b.name));
}
