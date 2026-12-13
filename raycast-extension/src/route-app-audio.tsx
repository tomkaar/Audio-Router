import {
  Action,
  ActionPanel,
  Application,
  Color,
  getApplications,
  Icon,
  Image,
  Keyboard,
  List,
  open,
  showToast,
  Toast,
} from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { useMemo, useState } from "react";

import {
  deleteDestination,
  deleteRule,
  Destination,
  DestinationStatus,
  Permission,
  putDestination,
  putRule,
  putSystemVolume,
  Rule,
} from "./api";
import { HelperUnavailable, isHelperUnavailable, messageOf, useHelperState } from "./helper-state";
import {
  findRule,
  formatVolume,
  isSameDestination,
  Output,
  refOf,
  refOfOutput,
  stepVolume,
  VOLUME_PRESETS,
  volumeBar,
  volumeChange,
  withoutDestination,
  withoutRule,
  withChanges,
  withDestination,
  withRule,
  withSystemVolume,
} from "./state-updates";

/**
 * What the shared volume actions act on: an app row or the System Volume row. `volume`/`muted` undefined: that
 * control doesn't exist (a device without volume or mute), so its actions are left out.
 */
interface Level {
  volume?: number;
  muted?: boolean;
  setVolume: (volume: number) => void;
  toggleMute: () => void;
}

/** Whatever a row stands for: an app, its rule if it has one, and which of the rule's devices the row is. */
interface Target {
  bundleId: string;
  name: string;
  rule?: Rule;
  /** The row's destination (a rule's rows are one per device). Undefined for an app without a rule. */
  destination?: Destination;
}

/**
 * Route App Audio: one list with four sections.
 *
 *   System         the default output's own volume (the macOS slider): a text bar, presets, Louder/Quieter, Mute
 *   Saved Rules    every rule, one row per device it plays on ("Main" first, then "Also"), each with its own
 *                  volume and status
 *   Playing Now    apps making sound that have no rule yet
 *   Applications   every installed app, only while searching (otherwise it would be hundreds of rows)
 *
 * Every row has: Route to ▸ System Default (Follows Changes) / <device> (a checklist: ✓ where the app plays, a pick
 * adds or removes that one device), Volume ▸ <preset>, Louder (⌘⇧↑), Quieter (⌘⇧↓), Mute/Unmute (⌘⇧M), Copy
 * Bundle ID, Refresh; rows with a rule also Remove Rule (⌃X). On a rule's rows the volume actions change that row's
 * device. Changing the
 * volume or mute of an app without a rule gives it a rule that follows the system default: a volume needs a tap, the
 * default keeps the app where it was playing. Changing the volume of a muted app unmutes it, like the volume keys.
 *
 * Two states replace or extend the list:
 *   - helper not running → an empty view with "Start AudioRouter" (`HelperUnavailable`)
 *   - permission not granted → a warning row on top, with "Open Privacy Settings"; the list stays usable
 *
 * The helper is the source of truth: this command keeps no state of its own. `useHelperState` shows the cached
 * state at once, refreshes it, and keeps it live while the list is open.
 */
export default function Command() {
  const [searchText, setSearchText] = useState("");
  const { state, error, isLoading: stateLoading, mutate, revalidate } = useHelperState();
  const { data: installed, isLoading: appsLoading } = useCachedPromise(installedApplications);

  // Icons come from the installed apps, looked up by bundle ID (case-insensitive, like macOS).
  const appsByBundleId = useMemo(
    () => new Map((installed ?? []).map((app) => [app.bundleId!.toLowerCase(), app])),
    [installed],
  );
  const iconFor = (bundleId: string): Image.ImageLike => {
    const app = appsByBundleId.get(bundleId.toLowerCase());
    return app ? { fileIcon: app.path } : Icon.AppWindow;
  };

  const system = state?.systemVolume;
  const devices = state?.devices ?? [];
  const rules = state?.rules ?? [];
  const ruled = new Set(rules.map((rule) => rule.bundleId.toLowerCase()));
  const playing = (state?.apps ?? []).filter((app) => app.isPlaying && !ruled.has(app.bundleId.toLowerCase()));
  const shown = new Set([...ruled, ...playing.map((app) => app.bundleId.toLowerCase())]);
  const others = searchText ? (installed ?? []).filter((app) => !shown.has(app.bundleId!.toLowerCase())) : [];

  /**
   * Route to ▸ is a checklist: picking a device the app doesn't play on adds it (an app without a rule gets one),
   * picking one it plays on takes it away. The last one going removes the rule, as on the helper.
   */
  async function toggleOutput(target: Target, output: Output) {
    const ref = refOfOutput(output);
    const destination = target.rule?.destinations.find((d) => isSameDestination(d, ref));
    if (!target.rule) await route(target, output);
    else if (destination) await stopRouting(target, destination);
    else await alsoRoute(target, output);
  }

  /** Gives an app without a rule its first device. */
  async function route(target: Target, output: Output) {
    const where = output === "system-default" ? "the system default" : output.name;
    const toast = await showToast({ style: Toast.Style.Animated, title: `Routing ${target.name} to ${where}…` });
    const body =
      output === "system-default"
        ? { followsSystemDefault: true, appName: target.name }
        : { deviceUID: output.uid, appName: target.name };
    try {
      const rule: Rule = await mutate(putRule(target.bundleId, body), {
        optimisticUpdate: (current) => current && withRule(current, target.bundleId, target.name, output),
      });
      toast.style = Toast.Style.Success;
      toast.title = `${target.name} → ${where}`;
      toast.message = statusTag(rule.status).label;
    } catch (error) {
      toast.style = Toast.Style.Failure;
      toast.title = `Couldn't route ${target.name}`;
      toast.message = messageOf(error);
    }
  }

  /** Also plays a routed app on `output`, after its other devices, at full volume. */
  async function alsoRoute(target: Target, output: Output) {
    const where = output === "system-default" ? "the system default" : output.name;
    const ref = refOfOutput(output);
    const toast = await showToast({ style: Toast.Style.Animated, title: `Also routing ${target.name} to ${where}…` });
    try {
      const rule: Rule = await mutate(putDestination(target.bundleId, ref), {
        optimisticUpdate: (current) => current && withDestination(current, target.bundleId, ref),
      });
      const added = rule.destinations.find((d) => isSameDestination(d, ref));
      toast.style = Toast.Style.Success;
      toast.title = `${target.name} also plays on ${where}`;
      toast.message = added ? statusTag(added.status, true).label : undefined;
    } catch (error) {
      toast.style = Toast.Style.Failure;
      toast.title = `Couldn't also route ${target.name}`;
      toast.message = messageOf(error);
    }
  }

  /** Stops playing the app on one device; its other devices play on. Its last device going removes the rule. */
  async function stopRouting(target: Target, destination: Destination) {
    const ref = refOf(destination);
    const where = destinationName(destination);
    const last = (target.rule?.destinations.length ?? 0) <= 1;
    const toast = await showToast({ style: Toast.Style.Animated, title: `Stopping ${target.name} on ${where}…` });
    try {
      await mutate(deleteDestination(target.bundleId, ref), {
        optimisticUpdate: (current) => current && withoutDestination(current, target.bundleId, ref),
      });
      toast.style = Toast.Style.Success;
      toast.title = last ? `${target.name} plays normally again` : `${target.name} no longer plays on ${where}`;
      toast.message = last
        ? "Its last device is gone, so the rule is too: system default output, full volume"
        : undefined;
    } catch (error) {
      toast.style = Toast.Style.Failure;
      toast.title = `Couldn't stop ${target.name} on ${where}`;
      toast.message = messageOf(error);
    }
  }

  /**
   * Sends volume/mute changes for a target. With a rule: only those fields, for the row's device; the helper keeps
   * the device (even an unplugged one) and fades that route, the others untouched. Without one: a rule that follows
   * the system default, so the app stays where it was playing, now on a tap.
   */
  async function changeLevel(target: Target, changes: { volume?: number; muted?: boolean }, success: string) {
    const destination = target.destination ?? target.rule?.destinations[0];
    try {
      if (target.rule && destination) {
        const ref = refOf(destination);
        await mutate(putDestination(target.bundleId, ref, changes), {
          optimisticUpdate: (current) => current && withDestination(current, target.bundleId, ref, changes),
        });
      } else {
        await mutate(putRule(target.bundleId, { followsSystemDefault: true, appName: target.name, ...changes }), {
          optimisticUpdate: (current) =>
            current &&
            withChanges(withRule(current, target.bundleId, target.name, "system-default"), target.bundleId, changes),
        });
      }
      await showToast({ style: Toast.Style.Success, title: success });
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't change the volume of ${target.name}`,
        message: messageOf(error),
      });
    }
  }

  async function changeVolume(target: Target, volume: number) {
    // An app without a rule plays at 100%, unmuted.
    const level = target.destination ?? target.rule ?? { volume: 1, muted: false };
    const change = volumeChange(levelName(target), level, volume);
    if ("already" in change) {
      // At the end of the range (or picking the current preset): say so, rather than doing nothing visible.
      await showToast({ style: Toast.Style.Success, title: change.already });
      return;
    }
    await changeLevel(target, change.changes, change.message);
  }

  async function toggleMute(target: Target) {
    const muted = !((target.destination ?? target.rule)?.muted ?? false);
    await changeLevel(target, { muted }, `${levelName(target)} ${muted ? "muted" : "unmuted"}`);
  }

  /** "Music", or "Music on EarPods" for one of several devices: whose level a toast talks about. */
  function levelName(target: Target): string {
    const several = (target.rule?.destinations.length ?? 0) > 1;
    return several && target.destination ? `${target.name} on ${destinationName(target.destination)}` : target.name;
  }

  // MARK: System volume

  async function changeSystem(changes: { volume?: number; muted?: boolean }, success: string) {
    try {
      await mutate(putSystemVolume(changes), {
        optimisticUpdate: (current) => current && withSystemVolume(current, changes),
      });
      await showToast({ style: Toast.Style.Success, title: success });
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Couldn't change the system volume",
        message: messageOf(error),
      });
    }
  }

  async function changeSystemVolume(volume: number) {
    const system = state?.systemVolume;
    if (system?.volume === undefined) return;
    const change = volumeChange("System volume", { volume: system.volume, muted: system.muted ?? false }, volume);
    if ("already" in change) {
      await showToast({ style: Toast.Style.Success, title: change.already });
      return;
    }
    await changeSystem(change.changes, change.message);
  }

  async function toggleSystemMute() {
    const muted = !(state?.systemVolume?.muted ?? false);
    await changeSystem({ muted }, `System volume ${muted ? "muted" : "unmuted"}`);
  }

  async function removeRule(target: Target) {
    const toast = await showToast({ style: Toast.Style.Animated, title: `Removing rule for ${target.name}…` });
    try {
      await mutate(deleteRule(target.bundleId), {
        optimisticUpdate: (current) => current && withoutRule(current, target.bundleId),
      });
      toast.style = Toast.Style.Success;
      toast.title = `${target.name} plays normally again`;
      toast.message = "System default output, full volume";
    } catch (error) {
      toast.style = Toast.Style.Failure;
      toast.title = `Couldn't remove the rule for ${target.name}`;
      toast.message = messageOf(error);
    }
  }

  // A fragment, not a section: on app rows these sit between Route to and Remove Rule. Louder/Quieter are always
  // there, also at 100%/0%, so a key press always gives feedback ("already at 100%").
  const volumeActions = ({ volume, muted, setVolume, toggleMute }: Level) => (
    <>
      {volume !== undefined && (
        <>
          <ActionPanel.Submenu title="Volume" icon={volumeIcon(volume)}>
            {VOLUME_PRESETS.map((preset) => (
              <Action
                key={preset}
                title={formatVolume(preset)}
                icon={Math.abs(preset - volume) < 0.005 ? Icon.CheckCircle : Icon.Circle}
                onAction={() => setVolume(preset)}
              />
            ))}
          </ActionPanel.Submenu>
          <Action
            title="Louder"
            icon={Icon.SpeakerUp}
            // ⌘⇧↑. Not ⌘↑/⌘↓: Raycast keeps those for jumping to the top/bottom of the list, they never reach an action.
            shortcut={Keyboard.Shortcut.Common.MoveUp}
            onAction={() => setVolume(stepVolume(volume, "up"))}
          />
          <Action
            title="Quieter"
            icon={Icon.SpeakerDown}
            shortcut={Keyboard.Shortcut.Common.MoveDown} // ⌘⇧↓
            onAction={() => setVolume(stepVolume(volume, "down"))}
          />
        </>
      )}
      {muted !== undefined && (
        <Action
          title={muted ? "Unmute" : "Mute"}
          icon={muted ? Icon.SpeakerOn : Icon.SpeakerOff}
          shortcut={{ modifiers: ["cmd", "shift"], key: "m" }}
          onAction={toggleMute}
        />
      )}
    </>
  );

  const refreshAction = (
    <Action
      title="Refresh"
      icon={Icon.ArrowClockwise}
      shortcut={Keyboard.Shortcut.Common.Refresh}
      onAction={revalidate}
    />
  );

  const actions = (target: Target) => {
    const level = target.destination ?? target.rule;
    return (
      <ActionPanel>
        <ActionPanel.Section>
          {routeToMenu(target)}
          {volumeActions({
            volume: level?.volume ?? 1,
            muted: level?.muted ?? false,
            setVolume: (volume) => changeVolume(target, volume),
            toggleMute: () => toggleMute(target),
          })}
          {target.rule && (
            <Action
              title="Remove Rule"
              icon={Icon.XMarkCircle}
              shortcut={Keyboard.Shortcut.Common.Remove}
              onAction={() => removeRule(target)}
            />
          )}
        </ActionPanel.Section>
        <ActionPanel.Section>
          <Action.CopyToClipboard
            title="Copy Bundle ID"
            content={target.bundleId}
            shortcut={Keyboard.Shortcut.Common.Copy}
          />
          {refreshAction}
        </ActionPanel.Section>
      </ActionPanel>
    );
  };

  /**
   * Route to ▸: a checklist of where the app plays (✓), the same on every row of the app. Picking toggles one device;
   * Raycast closes the panel after each pick, so several devices take several picks. "(Main)" marks the main device
   * while there are several.
   */
  const routeToMenu = (target: Target) => {
    const rule = target.rule;
    const main = rule && rule.destinations.length > 1 ? rule.destinations[0] : undefined;
    const item = (output: Output, title: string) => {
      const ref = refOfOutput(output);
      const plays = rule?.destinations.some((d) => isSameDestination(d, ref)) ?? false;
      return (
        <Action
          key={ref === "default" ? "default" : ref.deviceUID}
          title={main && isSameDestination(main, ref) ? `${title} (Main)` : title}
          icon={plays ? Icon.CheckCircle : Icon.Circle}
          onAction={() => toggleOutput(target, output)}
        />
      );
    };
    return (
      <ActionPanel.Submenu title="Route to" icon={Icon.Speaker}>
        {item("system-default", "System Default (Follows Changes)")}
        {/* "Current": routing here pins the device, it won't follow a later change of the default. */}
        {devices.map((device) => item(device, device.isDefault ? `${device.name} (Current Default)` : device.name))}
      </ActionPanel.Submenu>
    );
  };

  if (isHelperUnavailable(error, state)) {
    return <HelperUnavailable error={error} mutate={mutate} revalidate={revalidate} />;
  }

  return (
    <List
      isLoading={stateLoading || appsLoading}
      searchBarPlaceholder="Search apps…"
      onSearchTextChange={setSearchText}
      // Setting onSearchTextChange turns Raycast's own filtering off unless asked for; we only want to know
      // *whether* there's a search, Raycast still does the matching.
      filtering={{ keepSectionOrder: true }}
    >
      {system && (
        <List.Section title="System">
          <List.Item
            icon={system.muted ? Icon.SpeakerOff : volumeIcon(system.volume ?? 1)}
            title="System Volume"
            subtitle={system.deviceName}
            keywords={["volume", "system", "output", "sound", "mute"]}
            accessories={
              system.volume === undefined
                ? [{ text: "No volume control", tooltip: "This device's level is set on the device itself" }]
                : [
                    {
                      text: volumeBar(system.volume),
                      tooltip: "The default output's own volume, as in Control Center",
                    },
                    system.muted
                      ? { icon: Icon.SpeakerOff, text: "Muted", tooltip: `Unmutes at ${formatVolume(system.volume)}` }
                      : { text: formatVolume(system.volume) },
                  ]
            }
            actions={
              <ActionPanel>
                <ActionPanel.Section>
                  {volumeActions({
                    volume: system.volume,
                    muted: system.muted,
                    setVolume: changeSystemVolume,
                    toggleMute: toggleSystemMute,
                  })}
                </ActionPanel.Section>
                <ActionPanel.Section>{refreshAction}</ActionPanel.Section>
              </ActionPanel>
            }
          />
        </List.Section>
      )}

      {state && state.permission !== "granted" && (
        <List.Section title="Permission">
          <List.Item
            icon={{ source: Icon.Warning, tintColor: Color.Red }}
            title="AudioRouter can't route audio"
            subtitle={permissionHint(state.permission)}
            keywords={["permission", "privacy"]}
            actions={
              <ActionPanel>
                <Action title="Open Privacy Settings" icon={Icon.Gear} onAction={() => open(PRIVACY_SETTINGS_URL)} />
                <Action
                  title="Refresh"
                  icon={Icon.ArrowClockwise}
                  shortcut={Keyboard.Shortcut.Common.Refresh}
                  onAction={revalidate}
                />
              </ActionPanel>
            }
          />
        </List.Section>
      )}

      <List.Section title="Saved Rules">
        {rules.flatMap((rule) => {
          const several = rule.destinations.length > 1;
          return rule.destinations.map((destination, index) => {
            const status = statusTag(destination.status, several);
            const target = { bundleId: rule.bundleId, name: rule.appName ?? rule.bundleId, rule, destination };
            const ref = refOf(destination);
            return (
              <List.Item
                key={`${rule.bundleId}/${ref === "default" ? "default" : ref.deviceUID}`}
                icon={iconFor(rule.bundleId)}
                title={target.name}
                // Only for apps on several devices. Main: the first one picked (the next takes over if it goes).
                subtitle={several ? (index === 0 ? "Main" : "Also") : undefined}
                keywords={[rule.bundleId, destination.deviceName ?? ""]}
                accessories={[
                  destination.muted
                    ? {
                        icon: Icon.SpeakerOff,
                        text: "Muted",
                        tooltip: `Unmutes at ${formatVolume(destination.volume)}`,
                      }
                    : {
                        icon: volumeIcon(destination.volume),
                        text: formatVolume(destination.volume),
                        tooltip: "Volume",
                      },
                  {
                    icon: Icon.Speaker,
                    text: destinationName(destination),
                    tooltip: destination.followsSystemDefault ? "Follows the system default output" : undefined,
                  },
                  { tag: { value: status.label, color: status.color }, tooltip: destination.error ?? status.tooltip },
                ]}
                actions={actions(target)}
              />
            );
          });
        })}
      </List.Section>

      <List.Section title="Playing Now">
        {playing.map((app) => (
          <List.Item
            key={app.bundleId}
            icon={iconFor(app.bundleId)}
            title={app.name}
            keywords={[app.bundleId]}
            accessories={[{ icon: Icon.Play, tooltip: "Playing on the system default output" }]}
            actions={actions({ bundleId: app.bundleId, name: app.name })}
          />
        ))}
      </List.Section>

      <List.Section title="Applications">
        {others.map((app) => {
          const target = { bundleId: app.bundleId!, name: app.localizedName ?? app.name };
          return (
            <List.Item
              key={app.bundleId}
              icon={{ fileIcon: app.path }}
              title={target.name}
              keywords={[app.bundleId!]}
              actions={actions({ ...target, rule: state && findRule(state, target.bundleId) })}
            />
          );
        })}
      </List.Section>
    </List>
  );
}

/**
 * How each status looks: docs/api.md ▸ Rule status / Destination status. `several`: the row is one of several devices,
 * where a missing device doesn't send the app back to the default (it plays on the others).
 */
function statusTag(status: DestinationStatus, several = false): { label: string; color: Color; tooltip: string } {
  switch (status) {
    case "active":
      return { label: "Active", color: Color.Green, tooltip: "Playing on this device" };
    case "waiting-for-app":
      return { label: "Waiting for App", color: Color.SecondaryText, tooltip: "Routes as soon as the app starts" };
    case "device-missing":
      return {
        label: "Device Missing",
        color: Color.Orange,
        tooltip: several
          ? "Plays on its other devices until this one reconnects"
          : "On the default output until it reconnects",
      };
    case "same-device":
      return {
        label: "Same Device",
        color: Color.SecondaryText,
        tooltip: "Already plays on this device through another of its destinations: not played twice",
      };
    case "no-permission":
      return { label: "No Permission", color: Color.Red, tooltip: "System Audio Recording isn't granted" };
    case "error":
      return { label: "Error", color: Color.Red, tooltip: "Couldn't route; retried on the next change" };
    case "pending":
      return { label: "Pending", color: Color.SecondaryText, tooltip: "Being applied…" };
  }
}

/** "EarPods", "Default · MacBook Pro Speakers", or "Disconnected device". */
function destinationName(destination: Destination): string {
  return destination.followsSystemDefault
    ? `Default · ${destination.deviceName ?? "none"}`
    : (destination.deviceName ?? "Disconnected device");
}

function volumeIcon(volume: number): Image.ImageLike {
  if (volume <= 0) return Icon.SpeakerOff;
  return volume < 0.5 ? Icon.SpeakerLow : Icon.SpeakerHigh;
}

/** System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording (docs/api.md ▸ Permission). */
const PRIVACY_SETTINGS_URL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture";

function permissionHint(permission: Permission): string {
  switch (permission) {
    case "denied":
    case "unknown":
      return "Allow it under System Audio Recording, then reopen";
    case "notDetermined":
      return "Answer the prompt from AudioRouter, or allow it in Privacy Settings";
    case "granted":
      return "";
  }
}

/** Installed apps that have a bundle ID (the only kind a rule can name), sorted by name. */
async function installedApplications(): Promise<Application[]> {
  const apps = await getApplications();
  return apps
    .filter((app) => app.bundleId)
    .sort((a, b) => (a.localizedName ?? a.name).localeCompare(b.localizedName ?? b.name));
}
