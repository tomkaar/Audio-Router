// Optimistic updates: how the list should look *before* the helper has answered, so a change shows up instantly.
// The helper's answer (and the refresh after it) replaces this guess with the real state a moment later.
//
// Pure functions on `State`, no Raycast imports, so `node --test` covers them (test/state-updates.test.ts).
// `import type` is erased entirely when Node strips types, so the extensionless path never has to resolve at runtime.

import type { Device, Rule, State } from "./api";

/** The state with `bundleId` routed to `device`: the rule is added, or its device replaced, marked "pending". */
export function withRule(state: State, bundleId: string, appName: string, device: Device): State {
  const existing = findRule(state, bundleId);
  const rule: Rule = {
    bundleId: existing?.bundleId ?? bundleId, // keep the saved spelling, as the helper does
    appName: appName || existing?.appName,
    deviceUID: device.uid,
    deviceName: device.name,
    status: "pending",
  };
  return { ...state, rules: sortRules([...state.rules.filter((r) => r !== existing), rule]) };
}

/** The state without a rule for `bundleId` (the app follows the system default again). */
export function withoutRule(state: State, bundleId: string): State {
  const existing = findRule(state, bundleId);
  return existing ? { ...state, rules: state.rules.filter((r) => r !== existing) } : state;
}

/** Bundle IDs are case-insensitive, like on the helper side. */
export function findRule(state: State, bundleId: string): Rule | undefined {
  const key = bundleId.toLowerCase();
  return state.rules.find((rule) => rule.bundleId.toLowerCase() === key);
}

/** The helper's order: by app name (else bundle ID), case-insensitive. Plain `<`, like Swift's String comparison. */
export function sortRules(rules: Rule[]): Rule[] {
  const key = (rule: Rule) => (rule.appName ?? rule.bundleId).toLowerCase();
  return [...rules].sort((a, b) => (key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0));
}
