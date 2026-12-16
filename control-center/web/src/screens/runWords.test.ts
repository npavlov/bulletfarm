import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { expect, it } from "vitest";
import type { components } from "../api/schema";
import { phaseWord, runPhase, waitingOwner } from "./runWords";

interface Case { name: string; run: components["schemas"]["Run"]; state: string; waitingFor: string }

// The CLI answers the same cases in lib/panel-words.jq (tests/lib/panel_words_test.sh).
const cases = JSON.parse(readFileSync(resolve(process.cwd(), "../../tests/fixtures/panel-words/runs.json"), "utf8")) as Case[];

it.each(cases)("names the state and who acts next as the CLI does: $name", ({ run, state, waitingFor }) => {
  const phase = runPhase(run);
  expect(phaseWord(phase).word).toBe(state);
  expect(waitingOwner(run, phase)).toBe(waitingFor);
});
