import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import { runPath } from "./runApi";

export type UpdateStatus = components["schemas"]["RunUpdateStatus"];

/**
 * A finished run's branch against its target, and what it still allows. Read
 * when the run is opened, not polled: each read asks origin and the forge.
 */
export function useUpdateStatus(run: string, finished: boolean) {
  return useResource<UpdateStatus>(finished ? runPath(run, "update") : "", { interval: 0, failure: "Could not read the run's branch." });
}

export function commits(count: number): string {
  return `${count} commit${count === 1 ? "" : "s"}`;
}

/** What a finished run's Next line adds when its target has moved: the results are of an older base. */
export function olderBaseSentence(status: UpdateStatus | undefined): string {
  if (!status?.behind) return "";
  const { behind, target, sameFileCount } = status;
  const files = sameFileCount === undefined ? "" : sameFileCount === 0 ? ", in other files" : `, in ${sameFileCount} of the same files`;
  return ` It was verified on an older ${target}, which has moved ${commits(behind)} since${files}.`;
}

/** "3 commits behind main", with what an update brings or why there is none. */
export function branchWords(status: UpdateStatus): string {
  const { behind, target, update, profileChange } = status;
  if (behind === 0) return `Up to date with ${target}`;
  const parts = behind === undefined ? [] : [`${commits(behind)} behind ${target}`];
  if (!update.available) parts.push(`it cannot be updated: ${update.reason || "no reason was given"}`);
  else if (profileChange === "incoming") parts.push("an update brings in the newly approved project profile");
  if (profileChange === "not_on_target") parts.push(`the approved project profile is not on ${target} yet`);
  const text = parts.join("; ");
  return text.charAt(0).toUpperCase() + text.slice(1);
}
