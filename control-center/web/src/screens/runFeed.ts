/*
 * The open runs, shared by the Runs list and the navigation's "needs you"
 * count: both read the same address, so they share one request.
 */
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import { needsYou } from "./runWords";

/** The change events that make the run list out of date. */
export const runEvents: readonly string[] = ["run.", "unit."];
export const openRunsUrl = "/api/v1/runs";

/** How many open runs wait on the operator; undefined until known, so the count is left out rather than shown as 0. */
export function useNeedsYouCount(enabled: boolean): number | undefined {
  const runs = useResource<components["schemas"]["RunList"]>(enabled ? openRunsUrl : "", { failure: "Could not read the runs.", events: runEvents, remember: true });
  const list = runs.data?.runs;
  return Array.isArray(list) ? list.filter(run => needsYou(run)).length : undefined;
}
