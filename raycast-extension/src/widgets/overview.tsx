import { Action, ActionPanel, Color, Icon, launchCommand, LaunchType, showToast, Toast, Widget } from "@raycast/api";

import { PutOutputVolumeBody, putSystemVolume } from "../api";
import { messageOf } from "../helper-state";
import { formatVolume, overview, stepVolume, volumeChange, withSystemVolume } from "../state-updates";
import { helperEmptyState, isLoadingState, useLiveState } from "../widget-state";

/**
 * Audio Overview: three numbers. System Volume (the default output's own level, with a ring), Apps Routed, and
 * Routes Active: how many of the routes (one app on one device) are playing now, with a ring for the share.
 * Live while the card is visible, like the other widgets.
 *
 * System Volume's actions change it, as the System Volume row in Route App Audio does; clicking it mutes or unmutes.
 * The other two open Route App Audio.
 */
export default function Overview() {
  const live = useLiveState();
  const { state, error, update } = live;
  const system = state?.systemVolume;
  const numbers = state && overview(state);

  async function changeSystem(body: PutOutputVolumeBody) {
    try {
      const updated = await putSystemVolume(body);
      update((state) => withSystemVolume(state, { volume: updated.volume, muted: updated.muted }));
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Couldn't change the system volume",
        message: messageOf(error),
      });
    }
  }

  /** Like the commands: a volume pick while muted also unmutes; the current level does nothing. */
  async function setSystemVolume(volume: number) {
    if (system?.volume === undefined) return;
    const change = volumeChange("System volume", { volume: system.volume, muted: system.muted ?? false }, volume);
    if (!("already" in change)) await changeSystem({ volume, unmute: true });
  }

  const openRouteAppAudio = (
    <Action
      title="Open Route App Audio"
      icon={Icon.Speaker}
      onAction={() => launchCommand({ name: "route-app-audio", type: LaunchType.UserInitiated })}
    />
  );

  return (
    <Widget.Stats isLoading={isLoadingState(live)} actions={<ActionPanel>{openRouteAppAudio}</ActionPanel>}>
      {state && (
        <Widget.Stats.Item
          id="system-volume"
          title="System Volume"
          value={system?.volume === undefined ? "–" : system.muted ? "Muted" : formatVolume(system.volume)}
          fraction={system?.volume}
          color={system?.muted ? Color.SecondaryText : Color.Blue}
          tooltip={
            !system
              ? "No default output device"
              : system.volume === undefined
                ? `${system.deviceName}: no volume control, its level is set on the device itself`
                : system.muted
                  ? `${system.deviceName}: muted, unmutes at ${formatVolume(system.volume)}`
                  : system.deviceName
          }
          actions={
            <ActionPanel title="System Volume">
              {system?.muted !== undefined && (
                <Action
                  title={system.muted ? "Unmute" : "Mute"}
                  icon={system.muted ? Icon.SpeakerOn : Icon.SpeakerOff}
                  onAction={() => changeSystem({ muted: !system.muted })}
                />
              )}
              {system?.volume !== undefined && (
                <>
                  <Action
                    title="Louder"
                    icon={Icon.SpeakerUp}
                    onAction={() => setSystemVolume(stepVolume(system.volume!, "up"))}
                  />
                  <Action
                    title="Quieter"
                    icon={Icon.SpeakerDown}
                    onAction={() => setSystemVolume(stepVolume(system.volume!, "down"))}
                  />
                </>
              )}
              {openRouteAppAudio}
            </ActionPanel>
          }
        />
      )}
      {numbers && (
        <Widget.Stats.Item
          id="apps-routed"
          title="Apps Routed"
          value={String(numbers.appsRouted)}
          tooltip={
            numbers.appsRouted
              ? state!.rules.map((rule) => rule.appName ?? rule.bundleId).join(", ")
              : "No app is routed: route one from Route App Audio"
          }
          actions={<ActionPanel>{openRouteAppAudio}</ActionPanel>}
        />
      )}
      {numbers && (
        <Widget.Stats.Item
          id="routes-active"
          title="Routes Active"
          value={numbers.routes ? `${numbers.routesActive} / ${numbers.routes}` : "0"}
          fraction={numbers.routes ? numbers.routesActive / numbers.routes : undefined}
          color={Color.Green}
          tooltip={
            numbers.playing.length
              ? `Playing: ${numbers.playing.join(", ")}`
              : numbers.routes
                ? "Nothing routed is playing right now"
                : "No routes yet"
          }
          actions={<ActionPanel>{openRouteAppAudio}</ActionPanel>}
        />
      )}
      <Widget.EmptyState {...(helperEmptyState(error) ?? { title: "Loading…" })} />
    </Widget.Stats>
  );
}
