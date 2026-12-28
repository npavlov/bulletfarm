/*
 * Run vocabulary: recorded phases, states and outcomes as the words and tones an
 * operator reads. Screens never print a raw enum value; anything unknown is
 * humanised ("needs_review" → "Needs review"), never shown as-is.
 */
import type { components } from "../api/schema";
import type { StateTone } from "../design-system";

type Run = components["schemas"]["Run"];
type Detail = components["schemas"]["RunDetail"];
type Gate = components["schemas"]["RunGate"];

export type RunKind = "feature" | "qa" | "review" | "legacy";

export const kindWords: Record<RunKind, string> = {
  feature: "Feature",
  qa: "AI Manual QA",
  review: "Code Review",
  legacy: "Legacy run",
};

/** The lifecycle position of a run, as the panel names it. */
export type RunPhase =
  | "preparing" | "clarifying" | "awaiting_answers" | "planning" | "design_review" | "awaiting_approval" | "approved"
  | "implementing" | "testing" | "integrating" | "updating" | "gate_decision" | "step_failed" | "blocked" | "queued"
  | "qa_running" | "reviewing_change" | "harvested" | "finished" | "aborted" | "failed" | "cancelled"
  | "skipped" | "open" | "unknown" | HaltPhase;

/** A run that waits for Gas City while the city is stopped or suspended, or its rig is suspended. */
export type HaltPhase = "city_stopped" | "city_suspended" | "rig_suspended";

interface PhaseWord {
  word: string;
  tone: StateTone;
  /** The operator owns the next step. */
  needsYou?: boolean;
  /** The run is over. */
  finished?: boolean;
}

export const phaseWords: Record<RunPhase, PhaseWord> = {
  preparing: { word: "Preparing", tone: "wait" },
  clarifying: { word: "Clarifying", tone: "wait" },
  awaiting_answers: { word: "Awaiting answers", tone: "wait", needsYou: true },
  planning: { word: "Planning", tone: "wait" },
  design_review: { word: "Design review", tone: "wait" },
  awaiting_approval: { word: "Awaiting approval", tone: "wait", needsYou: true },
  approved: { word: "Approved", tone: "wait" },
  implementing: { word: "Implementing", tone: "wait" },
  testing: { word: "Testing", tone: "wait" },
  integrating: { word: "Integrating", tone: "wait" },
  updating: { word: "Updating", tone: "wait" },
  gate_decision: { word: "Gate decision", tone: "bad", needsYou: true },
  step_failed: { word: "Step failed", tone: "bad", needsYou: true },
  blocked: { word: "Blocked", tone: "bad", needsYou: true },
  queued: { word: "Queued", tone: "idle" },
  qa_running: { word: "Testing", tone: "wait" },
  reviewing_change: { word: "Reviewing", tone: "wait" },
  harvested: { word: "Harvested", tone: "ok", finished: true },
  finished: { word: "Finished", tone: "ok", finished: true },
  aborted: { word: "Aborted", tone: "bad", finished: true },
  failed: { word: "Failed", tone: "bad", finished: true },
  cancelled: { word: "Cancelled", tone: "idle", finished: true },
  skipped: { word: "Skipped", tone: "idle", finished: true },
  open: { word: "Open", tone: "idle" },
  unknown: { word: "State not recorded", tone: "idle" },
  city_stopped: { word: "City stopped", tone: "bad", needsYou: true },
  city_suspended: { word: "City suspended", tone: "bad", needsYou: true },
  rig_suspended: { word: "Rig suspended", tone: "bad", needsYou: true },
};

/** "needs_review" → "Needs review". For values with no word of their own. */
export function humanize(value: string | undefined): string {
  const text = (value ?? "").trim().replaceAll("_", " ").replaceAll("-", " ");
  if (!text) return "";
  return text[0]?.toUpperCase() + text.slice(1).toLowerCase();
}

/** The server prints phases as "Awaiting approval"; turn them back into keys. */
function key(value: string | undefined): string {
  return (value ?? "").trim().toLowerCase().replaceAll(" ", "_");
}

function featurePhase(raw: string, closed: boolean): RunPhase {
  switch (raw) {
    case "preparing": return "preparing";
    case "awaiting_answers": case "clarifying_questions": return "awaiting_answers";
    case "planning": case "replanning": return "planning";
    case "reviewing": return "design_review";
    case "awaiting_approval": case "design_approval": return "awaiting_approval";
    case "approved": return "approved";
    case "implementing": return "implementing";
    case "testing": return "testing";
    case "integrating": return "integrating";
    case "updating": return "updating";
    case "draft": return closed ? "harvested" : "integrating";
    case "blocked": return "blocked";
    case "aborted": case "run_aborted": return "aborted";
    case "failed": return "failed";
    case "queuing": case "queued": return "queued";
    case "skipped": return "skipped";
    case "closed": return "harvested";
    case "open": case "in_progress": return "open";
    default: return closed ? "finished" : raw ? "unknown" : "open";
  }
}

/** Where a run is. Uses the detail's recorded phase and gates when given, else the list's summary. */
export function runPhase(run: Run, detail?: Detail): RunPhase {
  const kind = (run.kind ?? "legacy") as RunKind;
  const next = detail?.nextAction ?? run.nextAction;
  const closed = run.status === "closed";
  const step = key(next?.currentStep);
  if (step === "run_aborted") return "aborted";
  // The server reports a halt only on an open run that waits for Gas City or an agent.
  if (next?.halted && !closed) return next.halted.haltedBy;
  if (next?.failure && !closed && !step.startsWith("blocked_unit")) return "step_failed";
  if (step.startsWith("blocked_unit") || next?.state === "blocked" && !closed && kind === "feature") return "blocked";
  if (!closed && pendingGate(detail, run)) return "gate_decision";
  if (kind === "qa") {
    const state = detail?.qa?.state ?? step.replace(/^manual_qa_/, "");
    switch (state) {
      case "preparing": return "preparing";
      case "running": return "qa_running";
      case "done": return "finished";
      case "blocked": return "blocked";
      case "aborted": return "aborted";
      default: return closed ? "finished" : run.status === "in_progress" ? "qa_running" : "open";
    }
  }
  if (kind === "review") {
    const outcome = step.replace(/^code_review_/, "");
    if (outcome === "pass") return "finished";
    if (outcome === "cancel") return "cancelled";
    if (outcome && outcome !== "workflow" && outcome !== "open" && outcome !== "in_progress" && outcome !== "closed") return "failed";
    return closed ? "finished" : "reviewing_change";
  }
  if (kind === "feature") {
    const raw = key(detail?.phase || run.phase) || step;
    let phase = featurePhase(raw, closed);
    // The recorded phase moves on at dispatch (a direct run says implementing), while
    // the run's stages show the Architect or Solo still deciding on clarifying questions.
    if (!closed && (["open", "planning", "implementing"] as RunPhase[]).includes(phase)
      && (detail?.stages ?? run.stages)?.find(stage => stage.id === "questions")?.state === "current") {
      phase = "clarifying";
    }
    if (closed && !phaseWords[phase].finished) phase = "finished";
    if (phase === "finished" && (detail?.proposalUrl || run.publishedHead)) return "harvested";
    return phase;
  }
  if (closed) return "finished";
  if (run.status === "blocked") return "blocked";
  return "open";
}

export function phaseWord(phase: RunPhase): PhaseWord {
  return phaseWords[phase];
}

/** True when the next step belongs to the operator. */
export function needsYou(run: Run, detail?: Detail): boolean {
  return Boolean(phaseWords[runPhase(run, detail)].needsYou);
}

/** Lower is more urgent: blocked, waiting on the operator, gate pending, active, queued. */
export function attentionRank(phase: RunPhase): number {
  if (phase === "blocked" || phase === "step_failed") return 0;
  if (phase === "awaiting_answers" || phase === "awaiting_approval" || isHalt(phase)) return 1;
  if (phase === "gate_decision") return 2;
  if (phaseWords[phase].tone === "wait") return 3;
  if (phase === "queued") return 4;
  return 5;
}

export function isHalt(phase: RunPhase): phase is HaltPhase {
  return phase === "city_stopped" || phase === "city_suspended" || phase === "rig_suspended";
}

/** "Feature: Export records" → "Export records"; "Manual QA: Export records" → "QA of Export records". */
export function runTitle(run: Pick<Run, "id" | "title"> & Partial<Pick<Run, "kind">>): string {
  const raw = (run.title ?? "").trim();
  // The pack titles a QA run with the feature's own title: "Manual QA: Feature: csv-export".
  let title = raw;
  for (let before = ""; before !== title;) {
    before = title;
    title = title.replace(/^(feature|ai manual qa|manual qa|qa|code review|review)\s*:\s*/i, "").trim();
  }
  // A QA run is titled with the feature it tests: keep its type so it never reads as that feature.
  if (run.kind === "qa" && title && title !== raw) return `QA of ${title}`;
  // A Code Review run is named by its change, written one way: "example/widgets #9", never "Code Review example/widgets #9" or "widgets#9".
  if (run.kind === "review" && title) {
    return title.replace(/^(code review|review)\s+(?=\S+\s*[#!]\d+$)/i, "").replace(/^(\S+?)\s*([#!])(\d+)$/, "$1 $2$3");
  }
  return title || run.id;
}

/**
 * A run's source when it says more than the title above it: "specs/checkout" under
 * "checkout" repeats it, as do a review's change and the feature a QA run tests.
 */
export function sourceNote(run: Pick<Run, "id" | "title" | "source"> & Partial<Pick<Run, "kind">>): string | undefined {
  if (!run.source) return "Source not recorded";
  const words = (text: string) => text.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
  const title = words(runTitle(run).replace(/^QA of /, ""));
  const last = run.source.replace(/\/+$/, "").split("/").pop() ?? "";
  const same = [run.source, last, last.replace(/\.\w+$/, ""), run.source.replace(/^feature\s+/i, "")].some(text => words(text) === title);
  return same ? undefined : run.source;
}

export function flowWord(flow: string | undefined): string {
  if (flow === "full") return "Full";
  if (flow === "direct") return "Direct";
  return humanize(flow);
}

export function modeWord(mode: string | undefined): string {
  if (mode === "manual") return "Manual approval";
  if (mode === "automatic") return "Automatic approval";
  return humanize(mode);
}

/**
 * Who acts next, in a short phrase for the list. Never a bead id. It is the
 * run detail's own "advanced by" (nextStep), from the next action the server
 * derived from recorded facts, so the list and the detail never disagree; a
 * step that waits for the operator keeps a short phrase. While agents hold
 * steps it says who works on what: "Security is writing checkout-recovery".
 */
export function waitingOwner(run: Run, phase = runPhase(run)): string {
  const known = workSentence(run.nextAction, phase) || unitsWaiting(run.nextAction, phase);
  if (known) return known;
  switch (phase) {
    case "awaiting_answers": return "You: answer questions";
    case "awaiting_approval": return "You: approve design";
    case "gate_decision": return "You: gate decision";
    case "step_failed": return "You: fix the failed step";
    case "blocked": return "You: resolve the block";
    case "clarifying": return run.flow === "direct" ? "Solo: clarifying questions" : "Architect: clarifying questions";
    case "city_stopped": return "You: start the city";
    case "city_suspended": return "You: resume the city";
    case "rig_suspended": return "You: resume the rig";
    default: return phaseWords[phase].finished ? "Nobody: finished" : nextStep(run, undefined).advancedBy;
  }
}

/** The sentence for the run's "Next" line, the role that advances it, and whether the operator does. */
export interface NextStep {
  sentence: string;
  advancedBy: string;
  yours: boolean;
  tone: "wait" | "idle" | "bad";
  /** The line's word: "Next", or "Failed" for a failed step. */
  title: string;
  /** When the state the operator acts on began: only for a step waiting on a person or one that failed. */
  since?: string;
  /** The failed step, when one stopped the run. */
  failure?: Failure;
  /** What Resume does now, when the run can be resumed. */
  resume?: Resume;
  /** The gate that waits for the operator's retry or skip, when one does. */
  gate?: Gate;
}

type Failure = components["schemas"]["RunFailure"];
type Resume = components["schemas"]["RunResume"];

/** "3 of 3 attempts", "1 attempt". */
export function attemptsWord(failure: Failure): string {
  if (failure.maxAttempts) return `${failure.attempts} of ${failure.maxAttempts} attempts`;
  return failure.attempts === 1 ? "1 attempt" : `${failure.attempts} attempts`;
}

/** "Integrate", "Implement for unit api". */
export function failedStepName(failure: Failure): string {
  return `${humanize(failure.step) || "A step"}${failure.unit ? ` for unit ${failure.unit}` : ""}`;
}

/** The gate attempt a failed step last recorded, if its output is known. */
export function failedGate(detail: Detail | undefined): Gate | undefined {
  const failure = (detail?.nextAction ?? detail?.run.nextAction)?.failure;
  if (!failure) return undefined;
  const gates = detail?.gates ?? [];
  return gates.find(gate => failure.gateId && gate.id === failure.gateId)
    ?? [...gates].reverse().find(gate => gate.step === failure.step && (gate.unit ?? "") === (failure.unit ?? "") && gate.outcome !== "pass");
}

const agentPhases: readonly RunPhase[] = ["clarifying", "planning", "design_review", "implementing", "testing", "integrating", "updating"];

/**
 * The gate that stopped and waits for the operator to retry or skip it: the
 * detail's first gate with a controlId, else the one the server's next action
 * names (the runs list has no gates, only that).
 */
export function pendingGate(detail?: Detail, run?: Run): Gate | undefined {
  const next = detail?.nextAction ?? run?.nextAction;
  if (detail?.run.status === "closed" || run?.status === "closed") return undefined;
  return (detail?.gates ?? []).find((gate) => gate.controlId) ?? (next?.pendingGate?.controlId ? next.pendingGate : undefined);
}

/**
 * What continues a blocked feature now, in the server's order: the resume it
 * allows, else retrying or skipping its pending gate, else abort. Rework
 * reopens only a finished, published feature, so it is never offered here.
 */
export function blockedAdvice(resume: Resume | undefined, gate: Gate | undefined): string {
  if (resume?.resumeStep === "unit") return "You: fix the cause, then resume the run; the design and the passed units stay";
  if (resume) return resume.spendsTokens ? "You: fix the cause, then resume the run; its agent works again"
    : "You: fix the cause, then resume the run to publish the verified work";
  if (gate) return `You: inspect the evidence, then retry or skip the ${gate.step} gate${gate.unit ? ` for unit ${gate.unit}` : ""}`;
  return "You: fix the cause, then abort the run and dispatch the spec again";
}

/** A server sentence with bead and session ids and bookkeeping left out. */
function cleanServerText(text: string | undefined): string {
  const parts = (text ?? "")
    .split(";")
    .map((part) => part.trim().replace(/, session \S+$/, ""))
    .filter((part) => part && !/^[a-z0-9]+(?:-[a-z0-9]+)+$/i.test(part) && !/Gas City confirms the transition/i.test(part));
  return [...new Set(parts)].join("; ");
}

/** Who works on what now, as the server names it, while agents hold a run's steps; "" otherwise. */
function workSentence(next: Run["nextAction"], phase: RunPhase): string {
  const working = agentPhases.includes(phase) || phase === "qa_running" || phase === "reviewing_change";
  return next?.holder && working ? cleanServerText(next.waitingFor) : "";
}

/** Which units wait for which, when that is all a run waits for; "" otherwise. */
function unitsWaiting(next: Run["nextAction"], phase: RunPhase): string {
  return next?.currentStep === "Unit dependencies" && agentPhases.includes(phase) ? cleanServerText(next.waitingFor) : "";
}

/** A feature run dispatch recorded and has not started: dispatch may still be starting it, or it stopped. */
function notStarted(resume: Resume): NextStep {
  return { sentence: "The run was recorded but has not started yet. If dispatch stopped, resume it to finish starting it.",
    advancedBy: "Dispatch; if it stopped, you: resume the run or abort it", yours: false, tone: "wait", title: "Next", resume };
}

export function nextStep(run: Run, detail: Detail | undefined, asker = "Architect"): NextStep {
  const phase = runPhase(run, detail);
  const flow = detail?.flow ?? run.flow;
  const units = run.progress.total > 0 ? ` (${run.progress.closed} of ${run.progress.total} units done)` : "";
  const gate = pendingGate(detail, run);
  const next = detail?.nextAction ?? run.nextAction;
  const since = next?.lastTransitionAt || undefined;
  const auto = (role: string, sentence: string): NextStep => ({ sentence, advancedBy: role, yours: false, tone: "idle", title: "Next" });
  const yours = (sentence: string, advancedBy: string, tone: NextStep["tone"]): NextStep =>
    ({ sentence, advancedBy, yours: true, tone, title: "Next", ...(since ? { since } : {}) });
  // Nothing advances while the city or the rig is halted: say so, and how to resume it.
  if (isHalt(phase) && next?.halted) {
    return yours(next.halted.message, `You: run ${next.halted.resume}`, "bad");
  }
  // A gate waits out an outage by itself: the forge or the bead store owes the next answer, not a role.
  if (next?.outage && !next.holder && !phaseWords[phase].finished) return auto(cleanServerText(next.advanceBy), `${next.waitingFor}.`);
  // A step of a feature that no agent session holds is not being worked on:
  // say what it waits for instead of naming a role at work. The list's runs
  // carry the same next action and stages as the detail.
  if (run.kind === "feature" && next && !next.holder && agentPhases.includes(phase) && !gate) {
    const current = (detail?.stages ?? run.stages ?? []).find(stage => stage.state === "current" || stage.state === "waiting");
    const where = current?.label || cleanServerText(next.currentStep) || "The run";
    const waiting = cleanServerText(next.waitingFor);
    if (waiting && waiting !== "Gas City to advance the recorded workflow") {
      const object = waiting.startsWith("Gas City") ? waiting : waiting.charAt(0).toLowerCase() + waiting.slice(1);
      // A hand-over that may have been cut off can be completed by resuming.
      return { ...auto(cleanServerText(next.advanceBy) || "Gas City", next.state === "waiting"
        ? `${where}: ${waiting}.`
        : `${where} waits for ${object}.`), ...(next.resume ? { resume: next.resume } : {}) };
    }
  }
  const work = gate ? "" : workSentence(next, phase);
  if (work) return auto(cleanServerText(next?.advanceBy) || "Gas City", `${work}${phase === "implementing" ? units : ""}.`);
  switch (phase) {
    case "step_failed": {
      const failure = next?.failure as Failure;
      const resume = next?.resume ?? undefined;
      return {
        sentence: `${failedStepName(failure)} failed after ${attemptsWord(failure)}: ${failure.error}`,
        advancedBy: !resume ? "You: fix the cause, then abort the run and dispatch the spec again"
          : resume.spendsTokens ? "You: fix the cause, then resume the run; its agent works again"
          : "You: fix the cause, then resume the run to publish the verified work",
        yours: true, tone: "bad", title: "Failed", failure, ...(resume ? { resume } : {}),
        ...(failure.failedAt || since ? { since: failure.failedAt || since } : {}),
      };
    }
    case "awaiting_answers":
      return yours(`The ${asker} asked clarifying questions and waits for your answers.`, "You: answer them or accept the proposed defaults", "wait");
    case "awaiting_approval":
      return yours("The reviewed design waits for your approval.", "You: approve it or send it back to the Architect", "wait");
    case "gate_decision":
      return { ...yours(gate
        ? `The ${gate.step} gate${gate.unit ? ` for unit ${gate.unit}` : ""} stopped at attempt ${gate.attempt} and waits for you.`
        : "A verification gate waits for your decision.", "You: retry or skip the gate", "bad"), ...(gate ? { gate } : {}) };
    case "blocked": {
      const unit = key(next?.currentStep).startsWith("blocked_unit") ? (next?.currentStep ?? "").replace(/^Blocked unit\s*/i, "").trim() : "";
      const reason = run.kind === "qa" ? detail?.qa?.blockedReason : "";
      const resume = run.kind === "feature" ? next?.resume ?? undefined : undefined;
      const blockedGate = run.kind === "feature" && !resume ? gate : undefined;
      return {
        ...yours(run.kind === "qa"
          ? `AI Manual QA is blocked${reason ? `: ${reason}` : "."}`
          : `${unit ? `Unit ${unit}` : "The run"} is blocked and waits for you.`,
        run.kind === "qa" ? "You: fix the cause, then start AI Manual QA of the feature again" : blockedAdvice(resume, blockedGate), "bad"),
        ...(next?.failure ? { failure: next.failure } : {}),
        ...(resume ? { resume } : {}),
        ...(blockedGate ? { gate: blockedGate } : {}),
      };
    }
    case "preparing":
      if (next?.resume) return notStarted(next.resume);
      return auto("Gas City", run.kind === "qa" ? "The isolated preview and the QA workflow are being prepared." : "The run's worktree is being prepared.");
    case "clarifying":
      return flow === "direct"
        ? auto("Solo", "Solo is checking whether the spec needs clarifying questions before implementing it.")
        : auto("Architect", "The Architect is checking whether the spec needs clarifying questions before writing the design.");
    case "planning":
      return auto("Architect", "The Architect is writing the design.");
    case "design_review":
      return auto("Design reviewer", "An independent reviewer is checking the design.");
    case "approved":
      return auto("Gas City", "The design is approved; the crew is starting.");
    case "implementing":
      return flow === "direct"
        ? auto("Solo", "Solo is implementing the spec.")
        : run.lightRework ? auto("Solo", "Solo is making the requested change on the run branch.")
        : auto("Hands", `The hands are implementing the design's units${units}.`);
    case "testing":
      return auto("Tester", "The Tester is checking the feature against the spec's acceptance criteria.");
    case "integrating":
      return auto("Integrate gate", "The units are being merged and the full checks run before the draft is published.");
    case "updating":
      return auto(flow === "direct" ? "Solo" : "Integrator", `${flow === "direct" ? "Solo" : "The Integrator"} is resolving the merge of the target branch; the gate then checks and publishes it.`);
    case "qa_running":
      return auto("QA agent", "The QA agent is exercising the feature and recording evidence.");
    case "reviewing_change":
      return auto("Reviewers", "Reviewers are checking the change; verified findings go to the publication gate.");
    case "queued":
      if (next?.resume) return notStarted(next.resume);
      return auto("Gas City", "The run is queued.");
    case "harvested":
      return auto("Nothing; the run is finished", detail?.proposalUrl ? "Finished. The draft pull or merge request is published." : "Finished.");
    case "finished":
      return auto("Nothing; the run is finished", run.kind === "qa" ? "Finished. The QA report is recorded." : run.kind === "review" ? "Finished. The review result is recorded." : "Finished.");
    case "aborted":
      // An abort that could not read what an interrupted publication left.
      if (run.status !== "closed" && next?.waitingFor && !next.waitingFor.startsWith("Nothing")) {
        return yours("The run's work has stopped, but the abort could not read whether the run had already published its change.",
          "You: abort the run again once origin and the forge answer", "bad");
      }
      // The run detail does not know whether the abort kept any worktree, so it promises none.
      return auto("Nothing; the run was aborted", "Aborted. No agent works on it any more.");
    case "failed":
      if (run.kind === "review") {
        const reason = detail?.review?.failureReason;
        return { ...auto("You: fix the cause, then request the review again",
          reason ? `The review failed. ${reason}` : "The review failed before it recorded a result."), tone: "bad", title: "Failed" };
      }
      return auto("You: inspect the evidence and start another run", "The run failed. Its recorded evidence can be inspected.");
    case "cancelled":
      return auto("Nothing; the run was cancelled", "Cancelled.");
    default: {
      const step = cleanServerText(next?.currentStep);
      const waiting = cleanServerText(next?.waitingFor);
      const sentence = [step && `Current step: ${step}.`, waiting && `Waiting for ${waiting.charAt(0).toLowerCase()}${waiting.slice(1)}.`].filter(Boolean).join(" ");
      return auto(cleanServerText(next?.advanceBy) || "Gas City", sentence || "No current step is recorded.");
    }
  }
}

export function unitStatusWord(status: string): { word: string; tone: StateTone } {
  switch (key(status)) {
    case "closed": case "passed": case "done": case "merged": return { word: "Done", tone: "ok" };
    case "in_progress": case "implementing": case "running": case "testing": return { word: "In progress", tone: "wait" };
    case "open": case "queued": case "pending": case "ready": return { word: "Waiting", tone: "idle" };
    case "blocked": return { word: "Blocked", tone: "bad" };
    case "failed": case "gate_failed": return { word: "Failed", tone: "bad" };
    case "skipped": return { word: "Skipped", tone: "idle" };
    case "tombstone": return { word: "Removed", tone: "idle" };
    default: return { word: humanize(status) || "Not recorded", tone: "idle" };
  }
}

/** A gate's workflow step in the stage words the stepper uses: "plan" → "Design". */
const gateStepWords: Record<string, string> = {
  clarify: "Questions",
  answers: "Answers",
  plan: "Design",
  review: "Design review",
  solo: "Implement",
  implement: "Implement",
  test: "Test",
  integrate: "Integrate",
  exercise: "Exercise",
  triage: "Triage",
  final: "Final review",
  publish: "Publish",
  resolve: "Resolve merge",
};

export function gateStepWord(step: string): string {
  return gateStepWords[step] ?? (humanize(step) || "Check");
}

export function gateResultWord(gate: Gate): { word: string; tone: StateTone } {
  if (gate.controlId) return { word: "Waiting for you", tone: "bad" };
  switch (gate.outcome) {
    case "pass": return { word: "Passed", tone: "ok" };
    case "fail": return { word: "Failed", tone: "bad" };
    case "error": return { word: "Could not run", tone: "bad" };
    case "timeout": return { word: "Timed out", tone: "bad" };
    case "skipped": return { word: "Skipped", tone: "idle" };
    case undefined: case "": return gate.status === "closed" ? { word: "Closed", tone: "idle" } : { word: "Running", tone: "wait" };
    default: return { word: humanize(gate.outcome), tone: "idle" };
  }
}

export const qaStateWords: Record<string, { word: string; tone: StateTone }> = {
  preparing: { word: "Preparing", tone: "wait" },
  running: { word: "Testing", tone: "wait" },
  done: { word: "Done", tone: "ok" },
  blocked: { word: "Blocked", tone: "bad" },
  aborted: { word: "Aborted", tone: "bad" },
  unknown: { word: "Unknown state", tone: "idle" },
};

export const criterionWords: Record<string, { word: string; tone: StateTone }> = {
  pass: { word: "Passed", tone: "ok" },
  fail: { word: "Failed", tone: "bad" },
  untested: { word: "Untested", tone: "idle" },
};

export const environmentWords: Record<string, { word: string; tone: StateTone }> = {
  stopped: { word: "Stopped", tone: "idle" },
  starting: { word: "Starting", tone: "wait" },
  running: { word: "Running", tone: "ok" },
  stopping: { word: "Stopping", tone: "wait" },
  failed: { word: "Failed", tone: "bad" },
};

export const fileStatusWords: Record<string, { word: string; tone: StateTone }> = {
  added: { word: "Added", tone: "ok" },
  modified: { word: "Modified", tone: "wait" },
  deleted: { word: "Deleted", tone: "bad" },
  renamed: { word: "Renamed", tone: "idle" },
};

export function verdictWord(verdict: string | undefined): string {
  switch (verdict) {
    case "pass": case "approve": case "approved": return "Approved";
    case "changes_requested": return "Changes requested";
    case "comment": return "Comments only";
    default: return humanize(verdict);
  }
}

const tokenFormat = new Intl.NumberFormat("en-US");

export function formatTokens(value: number): string {
  return tokenFormat.format(value);
}

const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", minimumFractionDigits: 2, maximumFractionDigits: 4 });

/** Micro-dollars as "$1.25"; null when no price is known. */
export function formatCost(microusd: number | null | undefined): string {
  return microusd == null ? "Unpriced" : money.format(microusd / 1_000_000);
}

export function shortSha(sha: string | undefined): string {
  return (sha ?? "").slice(0, 7);
}
