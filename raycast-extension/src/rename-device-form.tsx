import { Action, ActionPanel, Form, Icon, useNavigation } from "@raycast/api";
import { useState } from "react";

import { Device, MAX_DEVICE_NAME_LENGTH } from "./api";

/**
 * Rename… (⌘E) in Active Audio Device: one text field with the current name, macOS's as the placeholder (what an
 * empty field goes back to). The list's own `rename` does the request and the toast, so the list updates at once
 * (optimistically) and this form only closes once the helper took the name; a refusal keeps it open to try again.
 */
export function RenameDeviceForm(props: { device: Device; onRename: (name: string) => Promise<boolean> }) {
  const { device, onRename } = props;
  const { pop } = useNavigation();
  const [error, setError] = useState<string>();
  const systemName = device.systemName ?? device.name;

  async function submit(values: { name: string }) {
    const name = values.name.trim();
    if (name.length > MAX_DEVICE_NAME_LENGTH) {
      setError(`At most ${MAX_DEVICE_NAME_LENGTH} characters`);
      return;
    }
    if (await onRename(name)) pop();
  }

  return (
    <Form
      navigationTitle={`Rename ${device.name}`}
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Rename" icon={Icon.Pencil} onSubmit={submit} />
        </ActionPanel>
      }
    >
      <Form.TextField
        id="name"
        title="Name"
        defaultValue={device.name}
        placeholder={systemName}
        error={error}
        onChange={() => error && setError(undefined)}
        info="Shown everywhere Arlowe Audio Router names the device: its menu bar panel, these commands, the widgets and the volume overlay. Leave it empty for macOS's name."
      />
      <Form.Description title="macOS Name" text={systemName} />
    </Form>
  );
}
