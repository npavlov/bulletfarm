import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { expect, it } from "vitest";
import type { components } from "../api/schema";
import { nextStep, phaseWord, runPhase, waitingOwner } from "./runWords";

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
