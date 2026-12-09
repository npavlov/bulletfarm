/* The Stepper's state vocabulary and summaries, shared with screens. */

/**
 * The state of one lifecycle stage, as the server reports it
 * (`RunStage.state`). `waiting` means the stage waits for the operator.
 */
export type StepState = "done" | "current" | "waiting" | "blocked" | "failed" | "pending" | "skipped";

export interface StepperStep {
  id: string;
  label: string;
  state: StepState;
  /** A short qualifier: "revision 2", "3/5 units", "automatic". */
  detail?: string;
}

/** The word every state carries, so no state is colour alone. */
export const stepStateWords: Record<StepState, string> = {
  done: "done",
  current: "in progress",
  waiting: "needs you",
  blocked: "blocked",
  failed: "failed",
  pending: "not started",
  skipped: "skipped",
};

const active = new Set<StepState>(["current", "waiting", "blocked", "failed"]);

/** The step the run is at: the first that is in progress, waiting or stopped. */
export function currentStep<T extends StepperStep>(steps: readonly T[]): T | undefined {
  return steps.find((step) => active.has(step.state));
}

/**
 * A stage and its detail in words: "Implement 3/5 units". A detail that
 * already starts with the stage's name ("integrate failed after 3 of 3
 * attempts") stands alone, capitalised, so the name is not said twice.
 */
function stepText(step: StepperStep): string {
  if (!step.detail) return step.label;
  const label = step.label.toLowerCase();
  const detail = step.detail.trim();
  if (detail.toLowerCase().startsWith(label) && !/[a-z0-9]/i.test(detail.charAt(label.length))) {
    return detail.charAt(0).toUpperCase() + detail.slice(1);
  }
  return `${step.label} ${detail}`;
}

/** "Implement 3/5 units", "Approval · needs you", "Done" or "Not started". */
export function summarizeSteps(steps: readonly StepperStep[]): string {
  const step = currentStep(steps);
  if (!step) {
    return steps.some((s) => s.state === "done") && steps.every((s) => s.state === "done" || s.state === "skipped")
      ? "Done"
      : "Not started";
  }
  const text = stepText(step);
  return step.state === "current" ? text : `${text} · ${stepStateWords[step.state]}`;
}
