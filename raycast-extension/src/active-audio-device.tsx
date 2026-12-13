import { Action, ActionPanel, Color, Icon, Keyboard, List, open, showHUD, showToast, Toast } from "@raycast/api";

import { deleteActiveAudioDevice, Device, putActiveAudioDevice } from "./api";
import { HelperUnavailable, isHelperUnavailable, messageOf, useHelperState } from "./helper-state";
import { defaultFirst, formatVolume, volumeBar, withActiveAudioDevice } from "./state-updates";

/**
 * Active Audio Device: pick the device the volume keys (F10/F11/F12) control instead of the system default output.
 *
 * Lists the connected output devices, the same ones as Route App Audio's "Route to ▸", the system default first, each
 * with its own live volume bar, and a check on the active one. ↵ makes a device active and closes Raycast with a HUD. While one is set, every row also has
 * "Reset Audio Device" (⌃X), the same as the Reset Audio Device command.
 *
 * An active device that's unplugged stays set: it gets its own row on top (under its remembered name), since it
 * isn't in the device list, and the keys work as usual until it's back.
 *
 * Taking the keys needs Accessibility. Until it's granted (or when macOS refuses the tap anyway) a warning row on top
 * says so, with "Open Accessibility Settings"; picking a device then keeps the list open instead of closing with a
 * HUD that would claim the keys work.
 */
export default function Command() {
  const { state, error, isLoading, mutate, revalidate } = useHelperState();

  if (isHelperUnavailable(error, state)) {
    return <HelperUnavailable error={error} mutate={mutate} revalidate={revalidate} />;
  }

  // The system default on top: it's what the keys control without an active device, the usual starting point.
  const devices = defaultFirst(state?.devices ?? []);
  const active = state?.activeAudioDevice;

  async function makeActive(device: Device) {
    if (device.uid === active?.deviceUID) {
      await showToast({ style: Toast.Style.Success, title: `${device.name} is already the active audio device` });
      return;
    }
    try {
      const result = await mutate(putActiveAudioDevice(device.uid), {
        optimisticUpdate: (current) => current && withActiveAudioDevice(current, device),
      });
      switch (result.volumeKeys) {
        case "active":
          await showHUD(`Volume keys now control ${device.name}`);
          break;
        case "needs-accessibility":
          // The helper has just shown the system's Accessibility dialog.
          await showToast({
            style: Toast.Style.Failure,
            title: `${device.name} saved; allow Accessibility for AudioRouter`,
            message: "Until then the volume keys still control the system output",
          });
          break;
        case "tap-failed":
          await showToast({ style: Toast.Style.Failure, title: volumeKeysWarning("tap-failed").title });
          break;
      }
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't make ${device.name} the active audio device`,
        message: messageOf(error),
      });
    }
  }

  async function reset() {
    try {
      await mutate(deleteActiveAudioDevice(), {
        optimisticUpdate: (current) => current && withActiveAudioDevice(current, undefined),
      });
      await showToast({ style: Toast.Style.Success, title: "Volume keys control the system output again" });
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: "Couldn't reset", message: messageOf(error) });
    }
  }

  const sharedActions = (
    <ActionPanel.Section>
      {active && (
        <Action
          title="Reset Audio Device"
          icon={Icon.ArrowCounterClockwise}
          shortcut={Keyboard.Shortcut.Common.Remove}
          onAction={reset}
        />
      )}
      <Action
        title="Refresh"
        icon={Icon.ArrowClockwise}
        shortcut={Keyboard.Shortcut.Common.Refresh}
        onAction={revalidate}
      />
    </ActionPanel.Section>
  );

  return (
    <List isLoading={isLoading} searchBarPlaceholder="Search output devices…">
      {active && active.volumeKeys !== "active" && (
        <List.Section title="Volume Keys">
          <List.Item
            icon={{ source: Icon.Warning, tintColor: Color.Orange }}
            title={volumeKeysWarning(active.volumeKeys).title}
            subtitle={volumeKeysWarning(active.volumeKeys).subtitle}
            keywords={["accessibility", "permission"]}
            actions={
              <ActionPanel>
                <Action
                  title="Open Accessibility Settings"
                  icon={Icon.Gear}
                  onAction={() => open(ACCESSIBILITY_SETTINGS_URL)}
                />
                {sharedActions}
              </ActionPanel>
            }
          />
        </List.Section>
      )}
      {active && !active.isConnected && (
        <List.Section title="Active, Not Connected">
          <List.Item
            icon={{ source: Icon.CheckCircle, tintColor: Color.SecondaryText }}
            title={active.deviceName ?? active.deviceUID}
            subtitle="The volume keys work as usual until it's back"
            accessories={[{ tag: { value: "Disconnected", color: Color.Orange } }]}
            actions={<ActionPanel>{sharedActions}</ActionPanel>}
          />
        </List.Section>
      )}

      <List.Section title="Output Devices" subtitle={active ? undefined : "The volume keys control the system default"}>
        {devices.map((device) => {
          const isActive = device.uid === active?.deviceUID;
          return (
            <List.Item
              key={device.uid}
              icon={isActive ? { source: Icon.CheckCircle, tintColor: Color.Green } : Icon.Circle}
              title={device.name}
              keywords={[device.uid, device.transport]}
              accessories={[
                ...levelAccessories(device, isActive),
                ...(isActive ? [{ tag: { value: "Volume Keys", color: Color.Green } }] : []),
                ...(device.isDefault
                  ? [{ tag: "Default", tooltip: "The output selected in System Settings ▸ Sound" }]
                  : []),
              ]}
              actions={
                <ActionPanel>
                  <ActionPanel.Section>
                    <Action
                      title="Set as Active Audio Device"
                      icon={Icon.CheckCircle}
                      onAction={() => makeActive(device)}
                    />
                  </ActionPanel.Section>
                  {sharedActions}
                </ActionPanel>
              }
            />
          );
        })}
      </List.Section>
    </List>
  );
}

/**
 * A device's own level, live (the volume keys change the active one's): a bar and a percentage, or Muted. Every row
 * has one, so it's easy to see how loud a device is before making it the one the keys control.
 */
function levelAccessories(device: Device, isActive: boolean): List.Item.Accessory[] {
  if (device.volume === undefined) {
    return [
      {
        text: device.muted ? "Muted · No volume control" : "No volume control",
        tooltip: isActive
          ? "The volume keys go to macOS for this device"
          : "This device's level is set on the device itself",
      },
    ];
  }
  return [
    device.muted
      ? { icon: Icon.SpeakerOff, text: "Muted", tooltip: `Unmutes at ${formatVolume(device.volume)}` }
      : { text: formatVolume(device.volume) },
    { text: volumeBar(device.volume), tooltip: "The device's own volume" },
  ];
}

/** System Settings ▸ Privacy & Security ▸ Accessibility. */
const ACCESSIBILITY_SETTINGS_URL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility";

function volumeKeysWarning(status: "needs-accessibility" | "tap-failed"): { title: string; subtitle: string } {
  return status === "needs-accessibility"
    ? {
        title: "AudioRouter needs Accessibility",
        subtitle: "To take over the volume keys. Until then they control the system output",
      }
    : {
        title: "macOS refused the volume key tap",
        subtitle: "Remove AudioRouter from Accessibility and add it again",
      };
}
