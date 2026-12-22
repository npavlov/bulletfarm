/*
 * Words for the pack's formulas and the executions Guzzoline lists, so the
 * Formulas tab shows what a track does rather than its file name or an
 * internal convoy title.
 */
import { kindWords } from "./runWords";

const formulaNames: Record<string, string> = {
  "bulletfarm-plan": "Design (Architect)",
  "bulletfarm-design-review": "Design review",
  "bulletfarm-build": "Implementation (Hands)",
  "bulletfarm-build-tested": "Implementation with Testers",
  "bulletfarm-crew": "Specialist crew",
  "bulletfarm-crew-tested": "Specialist crew with Tester",
  "bulletfarm-unit": "One unit (Hand)",
  "bulletfarm-unit-tested": "One unit with Tester",
  "bulletfarm-unit-resume": "One unit, resumed",
  "bulletfarm-integrate": "Integration",
  "bulletfarm-direct": "Direct flow (Solo)",
  "bulletfarm-direct-tested": "Direct flow with Tester",
  "bulletfarm-qa": kindWords.qa,
  "bulletfarm-review": kindWords.review,
  "bulletfarm-review-lanes": "Code Review lanes",
  "bulletfarm-update": "Target branch update",
};

/** "Specialist crew with Tester" for bulletfarm-crew-tested; another formula keeps its own name. */
export function formulaWord(formula: string): string {
  if (!formula) return "No formula recorded";
  return formulaNames[formula] ?? formula;
}

/** "Crew for expens-cnu: security, tested, 1": the title the pipeline gives a specialist crew convoy. */
const crewTitle = /^Crew for (\S+): ([a-z]+), (tested|untested), (\d+)$/;

/** An execution's name in a list: its run's title, or for a crew convoy "Security crew 1 of expens-cnu". */
export function executionWord(title: string, runId: string): string {
  const crew = crewTitle.exec(title.trim());
  if (crew) {
    const role = crew[2] ?? "";
    return `${role.charAt(0).toUpperCase()}${role.slice(1)} crew ${crew[4]} of ${crew[1]}`;
  }
  return title.trim() || runId;
}
