/*
 * Automations: Code Review and AI Manual QA rules, saved by gc as order
 * files in the city's orders/ directory. The product says "automation"; the
 * API and the CLI keep gc's word "order".
 */
import type { components } from "./schema";
import { json, request, requestJSON } from "./client";

export type ReviewOrder = components["schemas"]["ReviewOrder"];
export type QaOrder = components["schemas"]["QaOrder"];
export type ReviewSettings = components["schemas"]["ReviewOrderSettings"];
export type QaSettings = components["schemas"]["QaOrderSettings"];
export type AutomationKind = "review" | "qa";
export type AutomationOutcome = components["schemas"]["AutomationOutcome"];
export type AutomationCheck = components["schemas"]["AutomationCheck"];
export type AutomationRun = components["schemas"]["AutomationRun"];
export type SweepResult = components["schemas"]["OrderSweepResult"];
export type ReviewPreview = components["schemas"]["ReviewDispatchResult"];
export type QaVerifyResult = components["schemas"]["QaOrderVerifyResult"];
export type QaVerifyChange = components["schemas"]["QaVerifyChange"];

export const reviewOrdersUrl = "/api/v1/review-orders";
export const qaOrdersUrl = "/api/v1/qa-orders";
export const pausedReviewOrdersUrl = reviewOrdersUrl + "?pausedOnly=true";
/** What makes an automation list out of date: its order file changed, or one of its runs did. */
export const automationEvents: readonly string[] = ["order.", "run."];

/** "review" for review-*, "qa" for qa-*; undefined for any other name. */
export function automationKindOf(name: string): AutomationKind | undefined {
  return name.startsWith("review-") ? "review" : name.startsWith("qa-") ? "qa" : undefined;
}

export function automationListUrl(kind: AutomationKind): string {
  return base(kind);
}

/** The AI Manual QA runs one automation started, newest first. */
export function qaRunsUrl(name: string): string {
  return `${qaOrdersUrl}/${encodeURIComponent(name)}/runs`;
}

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

/** Runs one sweep now. It starts runs, which spend tokens; the result says what happened. */
export async function sweepAutomation(kind: AutomationKind, name: string): Promise<SweepResult> {
  return requestJSON<SweepResult>(`${base(kind)}/${encodeURIComponent(name)}/sweep`, { method: "POST" }, "Could not run the automation.");
}

/** A dry run of unsaved Code Review settings: which open changes they would review next. Starts nothing. */
export async function previewReviewSettings(name: string, settings: ReviewSettings): Promise<ReviewPreview> {
  return requestJSON<ReviewPreview>("/api/v1/reviews/dispatch", json("POST", { order: name || undefined, dryRun: true, settings }),
    "Could not preview the automation.");
}

/**
 * A dry run of an AI Manual QA automation: for each open change, whether its next check would start QA, or why
 * it would skip it. With settings, unsaved settings are assessed under the name. Starts nothing, saves nothing.
 */
export async function verifyQaAutomation(name: string, settings?: QaSettings): Promise<QaVerifyResult> {
  return requestJSON<QaVerifyResult>(`${qaOrdersUrl}/${encodeURIComponent(name)}/verify`, json("POST", { settings }),
    "Could not verify the automation.");
}
