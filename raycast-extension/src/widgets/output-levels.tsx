import {
  Action,
  ActionPanel,
  Color,
  Icon,
  Image,
  launchCommand,
  LaunchType,
  showToast,
  Toast,
  Widget,
} from "@raycast/api";
import { useEffect, useState } from "react";

import {
  Device,
  getState,
  HelperNotRunningError,
  putActiveAudioDevice,
  putDeviceVolume,
  PutDeviceVolumeBody,
  State,
  subscribeToState,
  Transport,
} from "../api";
import { messageOf } from "../helper-state";
import { defaultFirst, deviceGauge, formatVolume, stepVolume, VOLUME_PRESETS, volumeChange } from "../state-updates";

/**
 * Output Levels: one ring per output device, filled to the device's own volume, the system default first (the same
 * order as Active Audio Device). Live while the card is visible; Raycast keeps the last complete display while a
 * hidden card refreshes (every 5 minutes, see package.json).
 *
 * Each ring has its own actions: clicking it mutes or unmutes the device (its first action), and the action panel
 * has Louder/Quieter, a Volume submenu and Make Active Audio Device. The card's own action opens Active Audio Device.
 */
export default function OutputLevels() {
  const { state, error, replaceDevice } = useLiveState();

  const devices = defaultFirst(state?.devices ?? []);
  const activeUID = state?.activeAudioDevice?.deviceUID;

  /** Sends a level change; the answer shows at once, and the event stream confirms it a moment later. */
  async function changeLevel(device: Device, body: PutDeviceVolumeBody, failure: string) {
    try {
      replaceDevice(await putDeviceVolume(device.uid, body));
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: failure, message: messageOf(error) });
    }
  }

  /** Like the commands: a volume pick while muted also unmutes; the current level does nothing. */
  async function setVolume(device: Device, volume: number) {
    if (device.volume === undefined) return;
    const change = volumeChange(device.name, { volume: device.volume, muted: device.muted === true }, volume);
    if ("already" in change) return;
    await changeLevel(device, change.changes, `Couldn't change ${device.name}'s volume`);
  }

  async function toggleMute(device: Device) {
    const muted = !device.muted;
    await changeLevel(device, { muted }, `Couldn't ${muted ? "mute" : "unmute"} ${device.name}`);
  }

  async function makeActive(device: Device) {
    try {
      const active = await putActiveAudioDevice(device.uid);
      // The keys may still need Accessibility: say so, as Active Audio Device does.
      if (active.volumeKeys !== "active") {
        await showToast({
          style: Toast.Style.Failure,
          title: `${device.name} saved; the volume keys need Accessibility for AudioRouter`,
        });
      }
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't make ${device.name} the active audio device`,
        message: messageOf(error),
      });
    }
  }

  const openActiveAudioDevice = (
    <Action
      title="Open Active Audio Device"
      icon={Icon.Speaker}
      onAction={() => launchCommand({ name: "active-audio-device", type: LaunchType.UserInitiated })}
    />
  );

  return (
    <Widget.Gauges
      isLoading={state === undefined && error === undefined}
      actions={<ActionPanel>{openActiveAudioDevice}</ActionPanel>}
    >
      {devices.map((device) => {
        const gauge = deviceGauge(device, activeUID);
        const volume = device.volume;
        return (
          <Widget.Gauges.Item
            key={device.uid}
            id={device.uid}
            title={device.name}
            subtitle={gauge.subtitle}
            value={gauge.value}
            fraction={gauge.fraction}
            icon={{ source: transportIcon(device.transport), tintColor: gauge.muted ? Color.SecondaryText : undefined }}
            color={gauge.muted ? Color.SecondaryText : undefined}
            tooltip={gauge.tooltip}
            actions={
              <ActionPanel title={device.name}>
                {device.muted !== undefined && (
                  <Action
                    title={device.muted ? "Unmute" : "Mute"}
                    icon={device.muted ? Icon.SpeakerOn : Icon.SpeakerOff}
                    onAction={() => toggleMute(device)}
                  />
                )}
                {volume !== undefined && (
                  <>
                    <Action
                      title="Louder"
                      icon={Icon.SpeakerUp}
                      onAction={() => setVolume(device, stepVolume(volume, "up"))}
                    />
                    <Action
                      title="Quieter"
                      icon={Icon.SpeakerDown}
                      onAction={() => setVolume(device, stepVolume(volume, "down"))}
                    />
                    <ActionPanel.Submenu title="Volume" icon={Icon.Speaker}>
                      {VOLUME_PRESETS.map((preset) => (
                        <Action
                          key={preset}
                          title={formatVolume(preset)}
                          icon={Math.abs(preset - volume) < 0.005 ? Icon.CheckCircle : Icon.Circle}
                          onAction={() => setVolume(device, preset)}
                        />
                      ))}
                    </ActionPanel.Submenu>
                  </>
                )}
                <ActionPanel.Section>
                  {device.uid !== activeUID && (
                    <Action title="Make Active Audio Device" icon={Icon.Keyboard} onAction={() => makeActive(device)} />
                  )}
                  {openActiveAudioDevice}
                </ActionPanel.Section>
              </ActionPanel>
            }
          />
        );
      })}
      <Widget.EmptyState {...emptyState(state, error)} />
    </Widget.Gauges>
  );
}

/**
 * The helper's state, live: fetched once (that's how an error such as "not running" is noticed; the event stream
 * just retries quietly), then replaced by every state the event stream sends. When AudioRouter starts later, the
 * stream's first state clears the error. Closed when Raycast stops the widget.
 *
 * `replaceDevice` puts an action's answer in at once, before the event stream brings the same change.
 */
function useLiveState(): { state?: State; error?: unknown; replaceDevice: (device: Device) => void } {
  const [live, setLive] = useState<{ state?: State; error?: unknown }>({});
  useEffect(() => {
    let streamed = false; // a state from the stream is newer than the fetch's answer, which mustn't overwrite it
    let closed = false;
    getState().then(
      (state) => !closed && !streamed && setLive({ state }),
      (error) => !closed && !streamed && setLive({ error }),
    );
    const subscription = subscribeToState((state) => {
      streamed = true;
      setLive({ state });
    });
    return () => {
      closed = true;
      subscription.close();
    };
  }, []);

  function replaceDevice(device: Device) {
    setLive((live) =>
      live.state
        ? { state: { ...live.state, devices: live.state.devices.map((d) => (d.uid === device.uid ? device : d)) } }
        : live,
    );
  }

  return { ...live, replaceDevice };
}

/** The card's text when there's no ring to show: not running, unreachable, or no output devices. */
function emptyState(state: State | undefined, error: unknown): Widget.EmptyState.Props {
  if (error instanceof HelperNotRunningError) {
    return { title: "AudioRouter isn't running", subtitle: "The levels show up as soon as it starts" };
  }
  if (error !== undefined) return { title: "Couldn't reach AudioRouter", subtitle: messageOf(error) };
  return { title: state ? "No output devices" : "Loading…" };
}

function transportIcon(transport: Transport): Image.Source {
  switch (transport) {
    case "bluetooth":
    case "bluetooth-le":
      return Icon.Bluetooth;
    case "usb":
      return Icon.Plug;
    case "hdmi":
    case "displayport":
    case "thunderbolt":
      return Icon.Monitor;
    case "airplay":
      return Icon.Wifi;
    default:
      return Icon.Speaker;
  }
}
