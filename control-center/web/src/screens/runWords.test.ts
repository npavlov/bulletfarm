import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { expect, it } from "vitest";
import type { components } from "../api/schema";
import { nextStep, phaseWord, runPhase, sourceNote, waitingOwner } from "./runWords";

interface Case { name: string; run: components["schemas"]["Run"]; state: string; waitingFor: string }

// The CLI answers the same cases in lib/panel-words.jq (tests/lib/panel_words_test.sh).
const cases = JSON.parse(readFileSync(resolve(process.cwd(), "../../tests/fixtures/panel-words/runs.json"), "utf8")) as Case[];

it.each(cases)("names the state and who acts next as the CLI does: $name", ({ run, state, waitingFor }) => {
  const phase = runPhase(run);
  expect(phaseWord(phase).word).toBe(state);
  expect(waitingOwner(run, phase)).toBe(waitingFor);
});

it("says which gate waits out an outage, and until when", () => {
  const waitingFor = "The forge: the integrate gate tries again until 13:10 UTC. HTTP 502 on GET repos/example/widgets";
  const run = { id: "demo-1", title: "Feature: export", status: "open", kind: "feature", flow: "full", phase: "integrating", owned: true, progress: { closed: 0, total: 0 },
    nextAction: { state: "active", currentStep: "Integrating", waitingFor, advanceBy: "The forge",
      outage: { outageOf: "forge", gate: "integrate gate", reason: "HTTP 502", since: "2026-01-02T13:00:00Z", retriesUntil: "2026-01-02T13:10:00Z" } } } as const;
  expect(nextStep(run, undefined)).toMatchObject({ sentence: `${waitingFor}.`, advancedBy: "The forge", yours: false });
});

it("offers Resume for a hand-over that may have been cut off", () => {
  const resume = { resumeStep: "replan", spendsTokens: true, summary: "Resume queues the design revision." } as const;
  const run = { id: "demo-1", title: "Feature: export", status: "open", kind: "feature", flow: "full", phase: "replanning", owned: true, progress: { closed: 0, total: 0 },
    nextAction: { state: "waiting", currentStep: "Replanning", waitingFor: "The Architect's next design revision to be queued", advanceBy: "The design gate; if it stopped, resume the run", resume } } as const;
  expect(nextStep(run, undefined)).toMatchObject({ sentence: "Replanning: The Architect's next design revision to be queued.", yours: false, resume });
});

it("asks to abort again when the abort could not read the publication", () => {
  const run = { id: "demo-1", title: "Feature: export", status: "open", kind: "feature", flow: "direct", phase: "implementing", owned: true, progress: { closed: 0, total: 0 },
    nextAction: { state: "blocked", currentStep: "Run aborted", waitingFor: "The abort to read from origin and the forge whether this run had already published its change",
      advanceBy: "Operator: abort the run again once origin and the forge answer" } } as const;
  expect(nextStep(run, undefined)).toMatchObject({ advancedBy: "You: abort the run again once origin and the forge answer", yours: true });
});

it("says who works on what in the Next line, and who that is without the session", () => {
  const run = { id: "demo-1", title: "Feature: checkout", status: "open", kind: "feature", flow: "full", phase: "implementing", owned: true, progress: { closed: 1, total: 3 },
    nextAction: { state: "active", currentStep: "Implement", holder: "hq-2a", waitingFor: "Backend is writing api; Security is writing login",
      advanceBy: "Backend, session hq-2a; Security, session hq-2b; Gas City confirms the transition" } } as const;
  expect(nextStep(run, undefined)).toMatchObject({
    sentence: "Backend is writing api; Security is writing login (1 of 3 units done).", advancedBy: "Backend; Security", yours: false });
});

it.each([
  ["Feature: checkout-recovery", "feature", "specs/checkout-recovery", undefined],
  ["Feature: checkout recovery", "feature", "specs/checkout-recovery/", undefined],
  ["Feature: checkout-recovery", "feature", "https://issues.example.com/browse/SHOP-218", "https://issues.example.com/browse/SHOP-218"],
  ["Review example/widgets #9", "review", "example/widgets #9", undefined],
  ["Manual QA: Feature: csv-export", "qa", "Feature csv-export", undefined],
  ["Feature: csv-export", "feature", "", "Source not recorded"],
] as const)("shows a run's source only when it adds to the title: %s", (title, kind, source, want) => {
  expect(sourceNote({ id: "demo-1", title, kind, source })).toBe(want);
});
