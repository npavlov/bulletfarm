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

/** "Implement 3/5 units", "Approval · needs you", "Done" or "Not started". */
export function summarizeSteps(steps: readonly StepperStep[]): string {
  const step = currentStep(steps);
  if (!step) {
    return steps.some((s) => s.state === "done") && steps.every((s) => s.state === "done" || s.state === "skipped")
      ? "Done"
      : "Not started";
  }
  const text = step.detail ? `${step.label} ${step.detail}` : step.label;
  return step.state === "current" ? text : `${text} · ${stepStateWords[step.state]}`;
}
