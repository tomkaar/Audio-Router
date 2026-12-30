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
import { Device, hideDevice, putActiveAudioDevice, putDeviceVolume, PutOutputVolumeBody, Transport } from "../api";
import { messageOf } from "../helper-state";
import {
  defaultFirst,
  deviceGauge,
  formatVolume,
  pickable,
  stepVolume,
  VOLUME_PRESETS,
  volumeChange,
  withDevice,
  withHidden,
} from "../state-updates";
import { helperEmptyState, isLoadingState, useLiveState } from "../widget-state";

/**
 * Output Levels: one ring per output device, filled to the device's own volume, the system default first (the same
 * order as Active Audio Device). Live while the card is visible; Raycast keeps the last complete display while a
 * hidden card refreshes (every 5 minutes, see package.json).
 *
 * Each ring has its own actions: clicking it mutes or unmutes the device (its first action), and the action panel
 * has Louder/Quieter, a Volume submenu, Make Active Audio Device and Hide Device. The card's own action opens Active
 * Audio Device, where hidden devices are shown again. A hidden device stays on the card while it's the default output
 * or the active device.
 */
export default function OutputLevels() {
  const live = useLiveState();
  const { state, error, update } = live;

  const activeUID = state?.activeAudioDevice?.deviceUID;
  const devices = defaultFirst(pickable(state?.devices ?? [], [activeUID]));

  /** Sends a level change; the answer shows at once, and the event stream confirms it a moment later. */
  async function changeLevel(device: Device, body: PutOutputVolumeBody, failure: string) {
    try {
      const updated = await putDeviceVolume(device.uid, body);
      update((state) => withDevice(state, updated));
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: failure, message: messageOf(error) });
    }
  }

  /** Like the commands: a volume pick while muted also unmutes; the current level does nothing. */
  async function setVolume(device: Device, volume: number) {
    if (device.volume === undefined) return;
    const change = volumeChange(device.name, { volume: device.volume, muted: device.muted === true }, volume);
    if ("already" in change) return;
    await changeLevel(device, { volume, unmute: true }, `Couldn't change ${device.name}'s volume`);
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
          title: `${device.name} saved; the volume keys need Accessibility for Arlowe Audio Router`,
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

  async function hide(device: Device) {
    try {
      await hideDevice(device.uid);
      update((state) => withHidden(state, device.uid, device.name, true));
      await showToast({
        style: Toast.Style.Success,
        title: `${device.name} hidden`,
        message: "Show it again from Active Audio Device",
      });
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: `Couldn't hide ${device.name}`, message: messageOf(error) });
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
    <Widget.Gauges isLoading={isLoadingState(live)} actions={<ActionPanel>{openActiveAudioDevice}</ActionPanel>}>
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
                  {!device.isHidden && (
                    <Action title="Hide Device" icon={Icon.EyeDisabled} onAction={() => hide(device)} />
                  )}
                  {openActiveAudioDevice}
                </ActionPanel.Section>
              </ActionPanel>
            }
          />
        );
      })}
      <Widget.EmptyState {...(helperEmptyState(error) ?? { title: "No output devices" })} />
    </Widget.Gauges>
  );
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
