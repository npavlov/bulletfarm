/*
 * The project's CI results for a run's published change, as the forge reports
 * them now: the two reads and their words. lib/panel-words.jq mirrors the
 * words for the CLI. Unknown is a state of its own and never reads as passed.
 */
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import type { StateTone } from "../design-system";
import { runPath } from "./runApi";
import { runEvents } from "./runFeed";
import { humanize, phaseWord, type NextStep, type RunPhase } from "./runWords";

export type RunChecks = components["schemas"]["RunChecks"];
export type ChecksState = components["schemas"]["ChecksState"];
export type ChangeCheck = components["schemas"]["ChangeCheck"];
type ChecksSummary = components["schemas"]["RunChecksSummary"];

/** The forge is asked once a minute while the view is open; the server shares each answer for a short time. */
const checksInterval = 60_000;

const stateWords: Record<ChecksState, { word: string; tone: StateTone }> = {
  passed: { word: "Passed", tone: "ok" },
  failed: { word: "Failing", tone: "bad" },
  running: { word: "Running", tone: "wait" },
  skipped: { word: "Skipped", tone: "idle" },
  none: { word: "None reported", tone: "idle" },
  unknown: { word: "Unknown", tone: "idle" },
};

export function checksWord(state: string | undefined): { word: string; tone: StateTone } {
  return stateWords[state as ChecksState] ?? stateWords.unknown;
}

/** One check: its state, in the forge's own word when that says more ("Timed out"). */
export function checkWord(check: ChangeCheck): { word: string; tone: StateTone } {
  switch (check.changeCheckState) {
    case "passed": return { word: "Passed", tone: "ok" };
    case "failed": {
      const result = check.result ?? "";
      return { word: ["failure", "failed", "error", ""].includes(result) ? "Failed" : humanize(result), tone: check.mayFail ? "idle" : "bad" };
    }
    case "running": return { word: "Running", tone: "wait" };
    case "skipped": return { word: "Skipped", tone: "idle" };
    default: return { word: "Unknown", tone: "idle" };
  }
}

/** "1 failed, 8 passed", failures first; empty when nothing was counted. */
export function countsWord(counts: RunChecks["counts"]): string {
  if (!counts) return "";
  return (["failed", "unknown", "running", "passed", "skipped"] as const)
    .filter(key => counts[key] > 0).map(key => `${counts[key]} ${key}`).join(", ");
}

/** The failed checks that count: not the ones the project allows to fail. */
export function failingChecks(checks: RunChecks | undefined): ChangeCheck[] {
  return checks?.checksState === "failed" ? checks.checks.filter(check => check.changeCheckState === "failed" && !check.mayFail) : [];
}

/** A finished run's state with its checks: a harvested run whose CI fails or still runs does not read as done. */
export function harvestWord(phase: RunPhase, state: ChecksState | undefined): { word: string; tone: StateTone } {
  if (phase === "harvested" && state === "failed") return { word: "Checks failing", tone: "bad" };
  if (phase === "harvested" && state === "running") return { word: "Checks running", tone: "wait" };
  return phaseWord(phase);
}

/** The harvested run's "Next" line with what the project's CI said about its draft. */
export function harvestStep(step: NextStep, checks: RunChecks | undefined): NextStep {
  if (!checks) return step;
  const published = "The draft pull or merge request is published";
  switch (checks.checksState) {
    case "failed": {
      const failing = failingChecks(checks);
      const names = failing.slice(0, 3).map(check => check.name).join(", ") + (failing.length > 3 ? ` and ${failing.length - 3} more` : "");
      return { ...step, tone: "bad", yours: true, title: "Checks failing",
        sentence: `${published}, but ${failing.length === 1 ? "a check fails" : `${failing.length} checks fail`} on it: ${names}.`,
        advancedBy: "You: send the failing checks to rework, or settle them on the forge" };
    }
    case "running": return { ...step, tone: "wait", sentence: `${published}. Its checks are still running.`, advancedBy: "The project's CI" };
    case "passed": return { ...step, sentence: `Finished. ${published} and its checks passed.` };
    case "none": return { ...step, sentence: `Finished. ${published}. The forge reports no checks for it.` };
    case "skipped": return { ...step, sentence: `Finished. ${published}. Every check on it was skipped.` };
    default: return { ...step, sentence: `Finished. ${published}. Whether its checks pass is unknown${checks.unavailable ? "; see Verification" : ""}.` };
  }
}

/** The checks of the run's published revision. Off without one; an answer for another revision is not used. */
export function useRunChecks(run: string, publishedHead: string | undefined) {
  const read = useResource<RunChecks>(publishedHead ? runPath(run, "checks") : "",
    { failure: "Could not read the change's checks.", interval: checksInterval, events: runEvents });
  return { ...read, data: read.data && read.data.headSha === publishedHead ? read.data : undefined };
}

/** One state per finished run, read beside the list so the list never waits for the forge. */
export function useHarvestChecks(enabled: boolean) {
  const read = useResource<components["schemas"]["RunChecksList"]>(enabled ? "/api/v1/run-checks" : "",
    { failure: "Could not read the changes' checks.", interval: checksInterval, events: runEvents });
  const byRun = new Map<string, ChecksSummary>((read.data?.runs ?? []).map(row => [row.runId, row]));
  return {
    /** Undefined while reading and for a run that was not read. */
    of: (run: { id: string; publishedHead?: string }): ChecksSummary | undefined => {
      const row = byRun.get(run.id);
      return row && row.headSha === run.publishedHead ? row : undefined;
    },
    settled: Boolean(read.data || read.error),
    /** Why checks are unknown, for one banner over the list. */
    problem: read.error ? read.error.message : read.data?.runs?.find(row => row.checksState === "unknown" && row.reason)?.reason,
  };
}
