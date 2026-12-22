/*
 * State words for the areas outside Runs, mapped into the four tones of the
 * design system's state vocabulary. Screens show these words, never the raw
 * enum the API returns. Run words live in runWords.ts.
 */
import type { AutomationCheck } from "../api/automations";
import type { StateTone } from "../design-system";
import { plural } from "./format";
import { humanize } from "./runWords";

export interface StateWord {
  word: string;
  tone: StateTone;
}

/** Gas City session states. */
const sessionWords: Record<string, StateWord> = {
  active: { word: "Running", tone: "wait" },
  awake: { word: "Running", tone: "wait" },
  creating: { word: "Starting", tone: "wait" },
  "start-pending": { word: "Starting", tone: "wait" },
  draining: { word: "Finishing", tone: "wait" },
  asleep: { word: "Asleep", tone: "idle" },
  suspended: { word: "Suspended", tone: "idle" },
  archived: { word: "Archived", tone: "idle" },
  closed: { word: "Closed", tone: "idle" },
  "failed-create": { word: "Failed to start", tone: "bad" },
  failed: { word: "Failed", tone: "bad" },
  quarantined: { word: "Quarantined", tone: "bad" },
};

export function sessionWord(state: string): StateWord {
  return sessionWords[state] ?? { word: humanize(state) || "Unknown", tone: "idle" };
}

/** An agent's role by its product name, as the runs list names it: "Security reviewer", "Manual QA". */
export function agentRoleWord(role: string): string {
  switch (role) {
    case "": return "Agent";
    case "manual-qa": return "Manual QA";
    case "qa-planner": return "QA planner";
    case "implementer": return "Hand";
    case "review-final": return "Final reviewer";
  }
  if (role.startsWith("reviewer-security")) return "Security reviewer";
  if (role.startsWith("reviewer")) return "Reviewer";
  return humanize(role);
}

/** How an agent's finished attempt at a step ended. */
export function agentResultWord(result: string | undefined): StateWord {
  switch (result) {
    case "pass": return { word: "Passed", tone: "ok" };
    case "fail": return { word: "Failed", tone: "bad" };
    case "error": return { word: "Gate could not run", tone: "bad" };
    case "timeout": return { word: "Timed out", tone: "bad" };
    case "skipped": return { word: "Skipped", tone: "idle" };
    case undefined: case "": return { word: "Finished", tone: "idle" };
    default: return { word: humanize(result), tone: "idle" };
  }
}

/** A session that needs a person: failed to start, quarantined, or running but quiet for long. */
export const quietAfterMinutes = 15;

export function sessionNeedsAttention(state: string, lastActiveAt: string | undefined, now = Date.now()): boolean {
  if (sessionWord(state).tone === "bad") return true;
  if (state !== "active" || !lastActiveAt) return false;
  const at = Date.parse(lastActiveAt);
  return !Number.isNaN(at) && now - at > quietAfterMinutes * 60_000;
}

/** Where a session's model or effort was read: its recorded responses, or the command gc launched it with. */
export type SettingSource = "recorded" | "configured";

const sourceWords: Record<SettingSource, string> = { recorded: "recorded", configured: "configured at launch" };

/** A session's model and effort sources in a few words, e.g. "recorded" or "model configured at launch, effort recorded". */
export function settingSourceWords(modelSource?: SettingSource, effortSource?: SettingSource): string {
  if (modelSource && effortSource && modelSource !== effortSource) {
    return `model ${sourceWords[modelSource]}, effort ${sourceWords[effortSource]}`;
  }
  const source = modelSource ?? effortSource;
  return source ? sourceWords[source] : "";
}

/** One value and its source: "high (recorded)", or "Unknown" when neither is known. */
export function settingWord(value: string | undefined, source: SettingSource | undefined): string {
  if (!value) return "Unknown";
  return source ? `${value} (${sourceWords[source]})` : value;
}

/** Health reads and dependency checks. */
export function healthWord(status: "ok" | "degraded" | "unavailable" | string): StateWord {
  if (status === "ok") return { word: "OK", tone: "ok" };
  if (status === "degraded") return { word: "Degraded", tone: "wait" };
  return { word: "Unavailable", tone: "bad" };
}

/** A doctor or preflight run in Health › Readiness. */
export function readinessWord(state: string): StateWord {
  switch (state) {
    case "ready": return { word: "Ready", tone: "ok" };
    case "notReady": return { word: "Not ready", tone: "bad" };
    case "running": return { word: "Running", tone: "wait" };
    case "unavailable": return { word: "Could not run", tone: "bad" };
    case "notRun": return { word: "Not run", tone: "idle" };
    default: return { word: humanize(state) || "Unknown", tone: "idle" };
  }
}

/** Which Bullet Farm pack the city names, in Health › Readiness. */
export function cityPackWord(packState: string): StateWord {
  switch (packState) {
    case "current": return { word: "Follows upgrades", tone: "ok" };
    case "pinned": return { word: "Pinned to one version", tone: "wait" };
    case "missing": return { word: "Version removed", tone: "bad" };
    case "none": return { word: "No pack", tone: "bad" };
    default: return { word: humanize(packState) || "Unknown", tone: "idle" };
  }
}

/** One doctor or preflight check. */
export function checkWord(ok: boolean): StateWord {
  return ok ? { word: "Passed", tone: "ok" } : { word: "Failed", tone: "bad" };
}

/** Token budgets. */
export function budgetWord(status: string): StateWord {
  switch (status) {
    case "ok": return { word: "Within budget", tone: "ok" };
    case "warning": return { word: "Close to limit", tone: "wait" };
    case "exhausted": return { word: "Over budget", tone: "bad" };
    case "unlimited": return { word: "Unlimited", tone: "idle" };
    default: return { word: humanize(status) || "Unknown", tone: "idle" };
  }
}

/** A Code Review verdict in the review history. */
export function reviewVerdictWord(verdict: string): StateWord {
  switch (verdict) {
    case "pass": case "approve": case "approved": return { word: "Approved", tone: "ok" };
    case "changes_requested": return { word: "Changes requested", tone: "wait" };
    case "comment": return { word: "Comments only", tone: "idle" };
    case "fail": return { word: "Failed", tone: "bad" };
    case "cancel": return { word: "Cancelled", tone: "idle" };
    default: return { word: humanize(verdict) || "Unknown", tone: "idle" };
  }
}

/** An automation rule: enabled, disabled, or paused by repeated failures. */
export function automationWord(enabled: boolean, pauseReason?: string): StateWord {
  if (pauseReason && !enabled) return { word: "Paused", tone: "bad" };
  return enabled ? { word: "Enabled", tone: "ok" } : { word: "Disabled", tone: "idle" };
}

/** How an automation's run went, from its last activity or its runs. */
export function automationOutcomeWord(outcome: string): StateWord {
  switch (outcome) {
    case "running": return { word: "Running", tone: "wait" };
    case "passed": return { word: "Passed", tone: "ok" };
    case "finished": return { word: "Finished", tone: "ok" };
    case "failed": return { word: "Failed", tone: "bad" };
    case "blocked": return { word: "Blocked", tone: "bad" };
    case "canceled": return { word: "Canceled", tone: "idle" };
    default: return { word: humanize(outcome) || "Unknown", tone: "idle" };
  }
}

/** What came of an automation's last check. One that found nothing to start is a working rule, not a problem. */
export function automationCheckWord(check: AutomationCheck): StateWord {
  switch (check.result) {
    case "running": return { word: "Checking now", tone: "wait" };
    case "started": return { word: `Started ${plural(check.startedRuns, "run")}`, tone: "ok" };
    case "nothing": return { word: "Nothing to start", tone: "idle" };
    case "limited": return { word: "At its limit", tone: "idle" };
    case "paused": return { word: "Paused itself", tone: "bad" };
    case "failed": return { word: "Check failed", tone: "bad" };
    case "interrupted": return { word: "Check interrupted", tone: "bad" };
    default: return { word: humanize(check.result) || "Unknown", tone: "idle" };
  }
}

/** The project profile as a whole: whether gates run the profile on screen. */
export function profileStateWord(state: string): StateWord {
  switch (state) {
    case "confirmed": return { word: "Confirmed", tone: "ok" };
    case "draft": return { word: "Draft", tone: "wait" };
    case "awaiting scout": return { word: "Awaiting scout", tone: "wait" };
    case "initial draft": return { word: "Initial draft", tone: "idle" };
    default: return { word: humanize(state) || "Unknown", tone: "idle" };
  }
}

/**
 * One command in a profile verification report. A start command still
 * serving after its grace period "Kept running", which is how it passes; a
 * command that exited 0 but left files behind fails verification.
 */
export function profileOutcomeWord(outcome: string, leftChanges = false): StateWord {
  if (leftChanges && (outcome === "passed" || outcome === "running")) return { word: "Left changes", tone: "bad" };
  switch (outcome) {
    case "passed": return { word: "Passed", tone: "ok" };
    case "running": return { word: "Kept running", tone: "ok" };
    case "failed": return { word: "Failed", tone: "bad" };
    case "timeout": return { word: "Timed out", tone: "bad" };
    case "unavailable": return { word: "Unavailable here", tone: "wait" };
    default: return { word: humanize(outcome) || "Unknown", tone: "idle" };
  }
}

/** A command the final gate ran on the run branch (bf.verification). */
export function verifiedCheckWord(result: string): StateWord {
  switch (result) {
    case "passed": return { word: "Passed", tone: "ok" };
    case "failed": return { word: "Failed", tone: "bad" };
    case "skipped": return { word: "Skipped", tone: "wait" };
    default: return { word: humanize(result) || "Unknown", tone: "idle" };
  }
}

/** What the final gate recorded for one acceptance criterion (bf.verification); lib/panel-words.jq mirrors it. */
export function criterionStateWord(state: string): StateWord {
  switch (state) {
    case "verified": return { word: "Verified", tone: "ok" };
    case "manual_qa": return { word: "Left to Manual QA", tone: "wait" };
    case "not_recorded": return { word: "Not recorded", tone: "idle" };
    default: return { word: humanize(state) || "Unknown", tone: "idle" };
  }
}

/** The role whose receipt says what verified a criterion. */
export function criterionRoleWord(role: string): string {
  return role === "implementer" ? "Hand" : humanize(role) || "Unknown";
}

/** gc order triggers, for the Schedule tab. */
export function triggerWord(trigger: string): string {
  switch (trigger) {
    case "cooldown": return "Every interval";
    case "cron": return "On a schedule";
    case "condition": return "When a condition holds";
    case "event": return "On an event";
    case "manual": return "Manual";
    default: return humanize(trigger) || "Unknown";
  }
}
