// Raycast Settings ▸ Extensions ▸ Arlowe Audio Router is where the helper's settings are changed from Raycast. Raycast lets
// an extension read its preferences but never write them, so they're the source of truth: whenever a command or
// widget gets the helper's state, a setting that differs is sent to the helper (which saves it in settings.json and
// acts on it). Once per run: Raycast restarts a command after its preferences change.

import { getPreferenceValues } from "@raycast/api";

import { putSettings, State } from "./api";
import { settingsToSync } from "./state-updates";

let sent = false;

/** Sends the preferences to the helper if its settings differ. Quiet: a failure is retried on the next state. */
export function syncSettings(state: State | undefined): void {
  if (sent || !state) return;
  const body = settingsToSync(state.settings, getPreferenceValues<Preferences>());
  if (!body) return;
  sent = true;
  putSettings(body).catch(() => {
    sent = false;
  });
}
