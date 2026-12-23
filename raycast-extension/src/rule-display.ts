// How rules look, wherever they're shown: Route App Audio's rows and the Routed Apps widget.

import { Color } from "@raycast/api";

import type { Destination, DestinationStatus } from "./api";

/**
 * How each status looks: web/content/docs/api/index.mdx ▸ Values ▸ Rule Status. `several`: the row is one of several devices,
 * where a missing device doesn't send the app back to the default (it plays on the others).
 */
export function statusTag(
  status: DestinationStatus,
  several = false,
): { label: string; color: Color; tooltip: string } {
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

/** "EarPods" (also while unplugged: the helper remembers names), "Default · MacBook Pro Speakers", or "Disconnected device" (no name known). */
export function destinationName(destination: Destination): string {
  return destination.followsSystemDefault
    ? `Default · ${destination.deviceName ?? "none"}`
    : (destination.deviceName ?? "Disconnected device");
}
