// What every widget needs from the helper: its state, kept live while the card is shown, and the card's text when
// there's nothing to show. The commands' `useHelperState` doesn't fit a widget: it shows failure toasts on its own,
// and a card can only show toasts from an action the user takes.

import { Widget } from "@raycast/api";
import { useEffect, useState } from "react";

import { getState, HelperNotRunningError, State, subscribeToState } from "./api";
import { messageOf } from "./helper-state";
import { syncSettings } from "./settings-sync";

/**
 * The helper's state, live: fetched once (that's how an error such as "not running" is noticed; the event stream
 * just retries quietly), then replaced by every state the event stream sends. When Arlowe Audio Router starts later, the
 * stream's first state clears the error. Closed when Raycast stops the widget.
 *
 * `update` applies an action's result at once (an answer from the helper, or what it will do), before the event
 * stream brings the same change.
 */
export function useLiveState(): { state?: State; error?: unknown; update: (change: (state: State) => State) => void } {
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

  // Raycast's preferences for the helper win over what the helper has (see settings-sync.ts).
  useEffect(() => syncSettings(live.state), [live.state]);

  const update = (change: (state: State) => State) =>
    setLive((live) => (live.state ? { state: change(live.state) } : live));

  return { ...live, update };
}

/** Whether the card is still waiting for its first state or error. */
export function isLoadingState(live: { state?: State; error?: unknown }): boolean {
  return live.state === undefined && live.error === undefined;
}

/** The card's text when the helper can't be reached (not running, or another error); undefined when it can. */
export function helperEmptyState(error: unknown): Widget.EmptyState.Props | undefined {
  if (error instanceof HelperNotRunningError) {
    return { title: "Arlowe Audio Router isn't running", subtitle: "This shows up as soon as it starts" };
  }
  if (error !== undefined) return { title: "Couldn't reach Arlowe Audio Router", subtitle: messageOf(error) };
  return undefined;
}
