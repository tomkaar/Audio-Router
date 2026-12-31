// What every view command needs from the helper: its state, kept live, and the views for when it can't be reached.
// Shared by Route App Audio and Active Audio Device.

import { Action, ActionPanel, Icon, Keyboard, List, showToast, Toast } from "@raycast/api";
import { MutatePromise, showFailureToast, useCachedPromise } from "@raycast/utils";
import { useEffect, useRef, useState } from "react";

import { getState, HelperNotRunningError, startHelper, State, subscribeToState } from "./api";
import { syncSettings } from "./settings-sync";

/**
 * The helper's state, live while the command is open.
 *
 * `useCachedPromise` shows the last known state the moment the command opens (Raycast caches it between runs), then
 * refreshes in the background. Changes go through `mutate`: the list updates optimistically at once, the request
 * runs, then the state is fetched again.
 *
 * It also listens to the helper's event stream (`GET /v1/events`): every state the helper sends replaces the data,
 * so changes made elsewhere (volume keys, a device plugged in, Music starting to play) show up by themselves.
 * Closing the command closes the stream.
 */
export function useHelperState() {
  const {
    data: state,
    error,
    isLoading,
    mutate,
    revalidate,
  } = useCachedPromise(getState, [], {
    keepPreviousData: true,
    // The default failure toast would say "Arlowe Audio Router isn't running" on top of the empty view saying the same.
    onError: (error) => {
      if (!(error instanceof HelperNotRunningError))
        showFailureToast(error, { title: "Couldn't load Arlowe Audio Router" });
    },
  });

  // The effect runs once (subscribe on open, close on unmount), so it reads the latest mutate/error through a ref
  // instead of capturing the first render's.
  const latest = useRef({ mutate, revalidate, error });
  latest.current = { mutate, revalidate, error };
  useEffect(() => {
    const subscription = subscribeToState((next) => {
      const { mutate, revalidate, error } = latest.current;
      if (error) {
        // An error view is showing (e.g. "Arlowe Audio Router isn't running") and the helper is back. mutate only replaces
        // data, so fetch properly once: that clears the error.
        revalidate();
        return;
      }
      // Replace the data with the helper's state. Not followed by a fetch (we have the state), no rollback.
      mutate(Promise.resolve(next), {
        optimisticUpdate: () => next,
        shouldRevalidateAfter: false,
        rollbackOnError: false,
      }).catch(() => {});
    });
    return () => subscription.close();
  }, []);

  // Raycast's preferences for the helper (Settings ▸ Extensions ▸ Arlowe Audio Router) win over what the helper has.
  useEffect(() => syncSettings(state), [state]);

  return { state, error, isLoading, mutate, revalidate };
}

/**
 * Whether to show `HelperUnavailable` instead of the command's list: the helper isn't running (the cached list is
 * hidden then: it would show routes as if they were live), or another error with nothing cached to show.
 */
export function isHelperUnavailable(error: unknown, state: State | undefined): boolean {
  return error instanceof HelperNotRunningError || (error !== undefined && state === undefined);
}

/**
 * The view for when `isHelperUnavailable`: not running → "Start Arlowe Audio Router"; another error → the error, with
 * Try Again.
 */
export function HelperUnavailable(props: {
  error: unknown;
  mutate: MutatePromise<State | undefined>;
  revalidate: () => void;
}) {
  const { error, mutate, revalidate } = props;
  const [starting, setStarting] = useState(false);

  async function start() {
    setStarting(true);
    const toast = await showToast({ style: Toast.Style.Animated, title: "Starting Arlowe Audio Router…" });
    try {
      // mutate waits for the start (which itself waits until the socket answers), then fetches the state again.
      await mutate(startHelper());
      toast.style = Toast.Style.Success;
      toast.title = "Arlowe Audio Router started";
    } catch (error) {
      toast.style = Toast.Style.Failure;
      toast.title = "Couldn't start Arlowe Audio Router";
      toast.message = messageOf(error);
    } finally {
      setStarting(false);
    }
  }

  if (error instanceof HelperNotRunningError) {
    return (
      <List isLoading={starting}>
        <List.EmptyView
          icon={Icon.SpeakerOff}
          title="Arlowe Audio Router isn't running"
          description="The helper app does the work; this command only controls it. Press ↵ to start it."
          actions={
            <ActionPanel>
              <Action title="Start Arlowe Audio Router" icon={Icon.Play} onAction={start} />
              <Action
                title="Try Again"
                icon={Icon.ArrowClockwise}
                shortcut={Keyboard.Shortcut.Common.Refresh}
                onAction={revalidate}
              />
            </ActionPanel>
          }
        />
      </List>
    );
  }

  return (
    <List>
      <List.EmptyView
        icon={Icon.Warning}
        title="Couldn't reach Arlowe Audio Router"
        description={messageOf(error)}
        actions={
          <ActionPanel>
            <Action title="Try Again" icon={Icon.ArrowClockwise} onAction={revalidate} />
          </ActionPanel>
        }
      />
    </List>
  );
}

/** The text for a failure toast. ApiError and HelperNotRunningError messages are written to be shown as-is. */
export function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}
