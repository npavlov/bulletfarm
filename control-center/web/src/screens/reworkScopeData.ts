import type { components } from "../api/schema";

export type ReworkRound = "light" | "full";

/** The changed texts by original criterion; an entry that is not there keeps its criterion. Undefined while the operator changes none. */
export type CriteriaEdits = Record<string, string> | undefined;

export const criteriaMissing = "Choose each criterion you change and enter its new text.";

/** What the API takes, or undefined while no criterion is chosen or a chosen one still reads as before or is empty. */
export function criteriaChanges(edits: CriteriaEdits): components["schemas"]["CriterionChange"][] | undefined {
  if (!edits) return [];
  const changes = Object.entries(edits).map(([original, changed]) => ({ original, changed: changed.trim() }));
  return changes.length > 0 && changes.every(change => change.changed && change.changed !== change.original.trim()) ? changes : undefined;
}
