import { showHUD } from "@raycast/api";
import { showFailureToast } from "@raycast/utils";

import { deleteActiveAudioDevice, getState, HelperNotRunningError } from "./api";

/**
 * Reset Audio Device (no view): clears the active audio device, so the volume keys control the system default output
 * again. No device's volume is changed. Reads the state first only to say what was reset.
 */
export default async function Command() {
  try {
    const active = (await getState()).activeAudioDevice;
    if (!active) {
      await showHUD("No active audio device: the volume keys already control the system output");
      return;
    }
    await deleteActiveAudioDevice();
    const name = active.deviceName ?? active.deviceUID;
    await showHUD(`Volume keys control the system output again (was ${name})`);
  } catch (error) {
    // Not running: nothing is taking over the keys right now, but the setting is still saved and would come back
    // with the helper, so say so rather than pretend it's reset.
    const title = error instanceof HelperNotRunningError ? "Arlowe Audio Router isn't running" : "Couldn't reset";
    await showFailureToast(error, { title });
  }
}
