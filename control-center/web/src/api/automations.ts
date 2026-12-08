/*
 * Automations: Code Review and AI Manual QA rules, saved by gc as order
 * files in the city's orders/ directory. The product says "automation"; the
 * API and the CLI keep gc's word "order".
 */
import type { components } from "./schema";
import { json, request } from "./client";

export type ReviewOrder = components["schemas"]["ReviewOrder"];
export type QaOrder = components["schemas"]["QaOrder"];
export type ReviewSettings = components["schemas"]["ReviewOrderSettings"];
export type QaSettings = components["schemas"]["QaOrderSettings"];
export type AutomationKind = "review" | "qa";

export const reviewOrdersUrl = "/api/v1/review-orders";
export const qaOrdersUrl = "/api/v1/qa-orders";
export const pausedReviewOrdersUrl = reviewOrdersUrl + "?pausedOnly=true";

function base(kind: AutomationKind): string {
  return kind === "review" ? reviewOrdersUrl : qaOrdersUrl;
}

/** Saves a new rule. It starts disabled. */
export async function createAutomation(kind: AutomationKind, name: string, settings: ReviewSettings | QaSettings) {
  await request(`${base(kind)}/${encodeURIComponent(name)}`, json("POST", settings), "Could not create the automation.");
}

/** Replaces a rule's settings. */
export async function editAutomation(kind: AutomationKind, name: string, settings: ReviewSettings | QaSettings) {
  await request(`${base(kind)}/${encodeURIComponent(name)}`, json("PUT", settings), "Could not save the automation.");
}

/** Turns a rule on or off. */
export async function setAutomationEnabled(kind: AutomationKind, name: string, enabled: boolean) {
  await request(`${base(kind)}/${encodeURIComponent(name)}/enabled`, json("PUT", { enabled }),
    enabled ? "Could not enable the automation." : "Could not disable the automation.");
}

/** Removes a rule's order file. History stays. */
export async function removeAutomation(kind: AutomationKind, name: string) {
  await request(`${base(kind)}/${encodeURIComponent(name)}`, { method: "DELETE" }, "Could not remove the automation.");
}
