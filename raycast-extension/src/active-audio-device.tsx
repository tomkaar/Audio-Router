import { Action, ActionPanel, Color, Icon, Keyboard, List, open, showHUD, showToast, Toast } from "@raycast/api";

import {
  deleteActiveAudioDevice,
  deleteDeviceName,
  Device,
  hideDevice,
  putActiveAudioDevice,
  putDeviceName,
  putDeviceVolume,
  showDevice,
} from "./api";
import { HelperUnavailable, isHelperUnavailable, messageOf, useHelperState } from "./helper-state";
import { RenameDeviceForm } from "./rename-device-form";
import {
  defaultFirst,
  formatVolume,
  isRenamed,
  pickable,
  stepVolume,
  volumeBar,
  volumeChange,
  withActiveAudioDevice,
  withDevice,
  withDeviceName,
  withHidden,
} from "./state-updates";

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
 * Louder (⌥→) and Quieter (⌥←) change a device's own volume, as in Route App Audio: 5% steps, and Louder while muted
 * also unmutes. Any device, active or not.
 *
 * Hide Device (⌃H) takes a device you never use out of this list, Route to ▸ and the Output Levels widget; Hidden
 * Devices at the bottom lists them (unplugged ones too) with Show Device. A hidden device still in use (the default
 * output, the active device) stays in the list, tagged Hidden.
 *
 * Rename… (⌘E) gives a device Arlowe Audio Router's own name, as the menu bar panel's Rename… does; a renamed device shows
 * macOS's name as its subtitle (and is found by it), and has Reset to macOS Name.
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
  const active = state?.activeAudioDevice;
  const devices = defaultFirst(pickable(state?.devices ?? [], [active?.deviceUID]));
  const listed = new Set(devices.map((d) => d.uid));
  const hidden = (state?.hiddenDevices ?? []).filter((h) => !listed.has(h.deviceUID));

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
            title: `${device.name} saved; allow Accessibility for Arlowe Audio Router`,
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

  async function setHidden(deviceUID: string, name: string, hide: boolean) {
    try {
      await mutate(hide ? hideDevice(deviceUID) : showDevice(deviceUID), {
        optimisticUpdate: (current) => current && withHidden(current, deviceUID, name, hide),
      });
      await showToast(
        hide
          ? { style: Toast.Style.Success, title: `${name} hidden`, message: "Show it again from Hidden Devices" }
          : { style: Toast.Style.Success, title: `${name} shown again` },
      );
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't ${hide ? "hide" : "show"} ${name}`,
        message: messageOf(error),
      });
    }
  }

  /**
   * Renames a device; blank goes back to macOS's name. The list shows the new name at once (optimistic update).
   * Resolves with whether it worked, so the form knows whether to close.
   */
  async function rename(device: Device, name: string): Promise<boolean> {
    const trimmed = name.trim();
    if (trimmed === device.name) return true; // nothing to change
    const shown = trimmed || device.systemName || device.name;
    try {
      const change = trimmed ? putDeviceName(device.uid, trimmed).then(() => undefined) : deleteDeviceName(device.uid);
      await mutate(change, {
        optimisticUpdate: (current) => current && withDeviceName(current, device.uid, trimmed || undefined),
      });
      await showToast({
        style: Toast.Style.Success,
        title: trimmed ? `Renamed to ${shown}` : `${shown} has macOS's name again`,
      });
      return true;
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't rename ${device.name}`,
        message: messageOf(error),
      });
      return false;
    }
  }

  /** Like Route App Audio: picking the current level says so; a pick while muted also unmutes. */
  async function setVolume(device: Device, volume: number) {
    if (device.volume === undefined) return;
    const change = volumeChange(device.name, { volume: device.volume, muted: device.muted === true }, volume);
    if ("already" in change) {
      await showToast({ style: Toast.Style.Success, title: change.already });
      return;
    }
    try {
      await mutate(putDeviceVolume(device.uid, { volume, unmute: true }), {
        optimisticUpdate: (current) => current && withDevice(current, { ...device, ...change.changes }),
      });
      await showToast({ style: Toast.Style.Success, title: change.message });
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: `Couldn't change ${device.name}'s volume`,
        message: messageOf(error),
      });
    }
  }

  // Always there, also at 100%/0% (the toast then says so), so a key press always gives feedback.
  const volumeActions = (device: Device) =>
    device.volume !== undefined && (
      <ActionPanel.Section>
        <Action
          title="Louder"
          icon={Icon.SpeakerUp}
          shortcut={{ modifiers: ["opt"], key: "arrowRight" }}
          onAction={() => setVolume(device, stepVolume(device.volume!, "up"))}
        />
        <Action
          title="Quieter"
          icon={Icon.SpeakerDown}
          shortcut={{ modifiers: ["opt"], key: "arrowLeft" }}
          onAction={() => setVolume(device, stepVolume(device.volume!, "down"))}
        />
      </ActionPanel.Section>
    );

  const hideAction = (device: Device) =>
    device.isHidden ? (
      <Action title="Show Device" icon={Icon.Eye} onAction={() => setHidden(device.uid, device.name, false)} />
    ) : (
      <Action
        title="Hide Device"
        icon={Icon.EyeDisabled}
        shortcut={{ modifiers: ["ctrl"], key: "h" }}
        onAction={() => setHidden(device.uid, device.name, true)}
      />
    );

  const renameActions = (device: Device) => (
    <>
      <Action.Push
        title="Rename…"
        icon={Icon.Pencil}
        shortcut={Keyboard.Shortcut.Common.Edit}
        target={<RenameDeviceForm device={device} onRename={(name) => rename(device, name)} />}
      />
      {isRenamed(device) && (
        <Action title="Reset to macOS Name" icon={Icon.ArrowCounterClockwise} onAction={() => rename(device, "")} />
      )}
    </>
  );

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
              subtitle={isRenamed(device) ? device.systemName : undefined}
              keywords={[device.uid, device.transport, ...(device.systemName ? [device.systemName] : [])]}
              accessories={[
                ...levelAccessories(device, isActive),
                ...(isActive ? [{ tag: { value: "Volume Keys", color: Color.Green } }] : []),
                ...(device.isDefault
                  ? [{ tag: "Default", tooltip: "The output selected in System Settings ▸ Sound" }]
                  : []),
                ...(device.isHidden
                  ? [{ tag: { value: "Hidden", color: Color.SecondaryText }, tooltip: "Listed while it's in use" }]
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
                    {hideAction(device)}
                    {renameActions(device)}
                  </ActionPanel.Section>
                  {volumeActions(device)}
                  {sharedActions}
                </ActionPanel>
              }
            />
          );
        })}
      </List.Section>

      {hidden.length > 0 && (
        <List.Section title="Hidden Devices" subtitle="Left out of the lists and widgets">
          {hidden.map((device) => {
            const name = device.deviceName ?? device.deviceUID;
            return (
              <List.Item
                key={device.deviceUID}
                icon={{ source: Icon.EyeDisabled, tintColor: Color.SecondaryText }}
                title={name}
                subtitle={device.isConnected ? undefined : "Not connected"}
                keywords={[device.deviceUID, "hidden"]}
                actions={
                  <ActionPanel>
                    <Action
                      title="Show Device"
                      icon={Icon.Eye}
                      onAction={() => setHidden(device.deviceUID, name, false)}
                    />
                    {sharedActions}
                  </ActionPanel>
                }
              />
            );
          })}
        </List.Section>
      )}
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
        title: "Arlowe Audio Router needs Accessibility",
        subtitle: "To take over the volume keys. Until then they control the system output",
      }
    : {
        title: "macOS refused the volume key tap",
        subtitle: "Remove Arlowe Audio Router from Accessibility and add it again",
      };
}
