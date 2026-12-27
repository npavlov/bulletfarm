import type { components } from "../api/schema";

export type ReworkRound = "light" | "full";

/** The changed texts by original criterion; an entry that is not there keeps its criterion. */
export type CriteriaEdits = Record<string, string>;

/** What the API takes, or undefined while a chosen criterion still reads as before or is empty. */
export function criteriaChanges(edits: CriteriaEdits): components["schemas"]["CriterionChange"][] | undefined {
  const changes = Object.entries(edits).map(([original, changed]) => ({ original, changed: changed.trim() }));
  return changes.every(change => change.changed && change.changed !== change.original.trim()) ? changes : undefined;
}
