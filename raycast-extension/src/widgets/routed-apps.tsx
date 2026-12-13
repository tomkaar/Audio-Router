import {
  Action,
  ActionPanel,
  Application,
  getApplications,
  Icon,
  Image,
  launchCommand,
  LaunchType,
  showToast,
  Toast,
  Widget,
} from "@raycast/api";
import { useEffect, useState } from "react";

import { deleteRule, Rule } from "../api";
import { messageOf } from "../helper-state";
import { destinationName, statusTag } from "../rule-display";
import { playingFirst, withoutRule } from "../state-updates";
import { helperEmptyState, isLoadingState, useLiveState } from "../widget-state";

/**
 * Routed Apps: one row per rule, playing apps first: the app's icon (its name on hover), the devices it plays on, and
 * its status in Route App Audio's colors. Live while the card is visible, like Output Levels.
 *
 * Clicking a row opens Route App Audio (its first action): a click is too easy to make by accident for something
 * that moves an app's sound. Stop Routing is the row's second action.
 */
export default function RoutedApps() {
  const live = useLiveState();
  const { state, error, update } = live;
  const iconFor = useAppIcons();

  const rules = playingFirst(state?.rules ?? []);

  async function stopRouting(rule: Rule) {
    const name = rule.appName ?? rule.bundleId;
    try {
      await deleteRule(rule.bundleId);
      update((state) => withoutRule(state, rule.bundleId));
      await showToast({
        style: Toast.Style.Success,
        title: `${name} plays normally again`,
        message: "System default output, full volume",
      });
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't stop routing ${name}`,
        message: messageOf(error),
      });
    }
  }

  const openRouteAppAudio = (
    <Action
      title="Open Route App Audio"
      icon={Icon.Speaker}
      onAction={() => launchCommand({ name: "route-app-audio", type: LaunchType.UserInitiated })}
    />
  );

  return (
    <Widget.List
      layout={Widget.List.Layout.Rows}
      isLoading={isLoadingState(live)}
      actions={<ActionPanel>{openRouteAppAudio}</ActionPanel>}
    >
      {rules.map((rule) => {
        const several = rule.destinations.length > 1;
        const status = statusTag(rule.status, several);
        return (
          <Widget.List.Item
            key={rule.bundleId}
            id={rule.bundleId}
            // The icon says which app it is (its name on hover); the row's text is where it plays.
            icon={{ value: iconFor(rule.bundleId), tooltip: rule.appName ?? rule.bundleId }}
            title={rule.destinations.map(destinationName).join(" + ")}
            accessories={[
              ...(rule.muted ? [{ icon: Icon.SpeakerOff, tooltip: "Muted" }] : []),
              {
                text: { value: status.label, color: status.color },
                tooltip: rule.error ?? status.tooltip,
              },
            ]}
            actions={
              <ActionPanel title={rule.appName ?? rule.bundleId}>
                {openRouteAppAudio}
                <Action
                  title="Stop Routing"
                  icon={Icon.XMarkCircle}
                  style={Action.Style.Destructive}
                  onAction={() => stopRouting(rule)}
                />
              </ActionPanel>
            }
          />
        );
      })}
      <Widget.EmptyState
        {...(helperEmptyState(error) ?? { title: "No routed apps", subtitle: "Route one from Route App Audio" })}
      />
    </Widget.List>
  );
}

/**
 * Each app's own icon, looked up by bundle ID among the installed apps (case-insensitive, like macOS), as Route App
 * Audio does; a generic one until they're loaded, or for an app that isn't installed.
 */
function useAppIcons(): (bundleId: string) => Image.ImageLike {
  const [apps, setApps] = useState<Map<string, Application>>(new Map());
  useEffect(() => {
    let closed = false;
    getApplications().then(
      (installed) =>
        !closed && setApps(new Map(installed.filter((a) => a.bundleId).map((a) => [a.bundleId!.toLowerCase(), a]))),
      () => {}, // keep the generic icons
    );
    return () => {
      closed = true;
    };
  }, []);
  return (bundleId) => {
    const app = apps.get(bundleId.toLowerCase());
    return app ? { fileIcon: app.path } : Icon.AppWindow;
  };
}
