/*
 * How an automation is described to a person: its type, repository, trigger
 * and what enabling it does. Shared by the Rules table, the wizards and the
 * pause banners.
 */
import type { AutomationKind, QaOrder, ReviewOrder, ReviewSettings } from "../api/automations";
import { plural } from "./format";

/** One rule, of either kind. */
export interface AutomationTarget {
  kind: AutomationKind;
  order: ReviewOrder | QaOrder;
}

export const automationKindWords: Record<AutomationKind, string> = {
  review: "Code Review",
  qa: "AI Manual QA",
};

export const defaultInterval = "5m";
export const defaultReviewsPerCheck = 5;

export const wholeChangeLabel = "Review the whole change, not only what changed since";

/** What reviewing a change again does, by whether its revision was reviewed before; undefined when that is not known. */
export function reviewAgainWords(sameHead: boolean | undefined): string {
  if (sameHead) return "Another review runs every reviewer again and spends tokens again.";
  const since = "checks whether the earlier findings were fixed and reviews what changed since";
  return sameHead === false
    ? `Another review ${since}; it spends tokens again.`
    : `Another review spends tokens again. When the change has a new revision, it ${since}.`;
}

export function forgeWord(forge: string | undefined): string {
  return forge === "gitlab" ? "GitLab" : "GitHub";
}

export function changeWord(forge: string | undefined): string {
  return forge === "gitlab" ? "merge request" : "pull request";
}

/** "github.com/acme/widgets" when a host is set, else "acme/widgets". */
export function repositoryName(order: { host?: string; repository: string }): string {
  return [order.host, order.repository].filter(Boolean).join("/");
}

/** "every 5m". */
export function everyWords(interval: string | undefined): string {
  return `every ${interval || defaultInterval}`;
}

/** The filters of a Code Review rule as short phrases: "target main", "skip drafts". */
export function reviewFilterWords(settings: Pick<ReviewSettings, "filters">): string[] {
  const f = settings.filters;
  if (!f) return ["skip drafts"];
  const words: string[] = [];
  for (const [label, values] of [
    ["authors", f.authors], ["labels", f.labels_include], ["not labelled", f.labels_exclude],
    ["target", f.target_branches], ["paths", f.paths],
  ] as const) {
    if (values?.length) words.push(`${label} ${values.join(", ")}`);
  }
  if (f.skip_drafts ?? true) words.push("skip drafts");
  if (f.max_changed_lines) words.push(`up to ${f.max_changed_lines} changed lines`);
  return words;
}

/** What starts the rule, in one line. */
export function triggerWords(kind: AutomationKind, order: ReviewOrder | QaOrder): string {
  if (kind === "qa") return `Draft → ready for review · ${everyWords(order.interval)}`;
  const filters = reviewFilterWords(order as ReviewOrder);
  return [`New or updated PR/MR`, ...filters, everyWords(order.interval)].join(" · ");
}

/** Where a review's findings go, said before and after it starts. Empty when the automation's mode is not known. */
export function postsFindingsWords(posts: boolean | undefined): string {
  if (posts === undefined) return "";
  return posts ? "Its findings will be posted on the change."
    : "Its findings are only recorded here: nothing is posted on the change.";
}

/** "Posts findings" or "Report only". */
export function reviewModeWords(mode: string | undefined): string {
  return mode === "post" ? "Posts findings" : "Report only";
}

/** The consequence of turning a rule on, for its confirmation. */
export function enableConsequence(kind: AutomationKind, order: ReviewOrder | QaOrder): string {
  const repo = repositoryName(order);
  const every = everyWords(order.interval);
  if (kind === "qa") {
    return `${every[0]?.toUpperCase()}${every.slice(1)} it checks ${repo}. When an observed draft ${changeWord(order.forge)} becomes ready for review, AI Manual QA tests the finished feature at its published revision and spends tokens.`;
  }
  const review = order as ReviewOrder;
  const perCheck = review.caps?.max_reviews_per_sweep ?? defaultReviewsPerCheck;
  const outcome = review.mode === "post"
    ? `posts its findings to ${forgeWord(review.forge)}`
    : "records its findings without posting them";
  return `${every[0]?.toUpperCase()}${every.slice(1)} it reviews up to ${perCheck} eligible ${changeWord(review.forge)}s in ${repo}, spends tokens, and ${outcome}.`;
}

/** The saved order name: a person may type "widgets" for "review-widgets". */
export function orderName(kind: AutomationKind, typed: string): string {
  const name = typed.trim();
  const prefix = kind === "review" ? "review-" : "qa-";
  return !name || name.startsWith(prefix) ? name : prefix + name;
}

export function validOrderName(kind: AutomationKind, name: string): boolean {
  const pattern = kind === "review" ? /^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$/ : /^qa-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$/;
  return pattern.test(name);
}

/** "Code Review for acme/widgets". */
export function automationTitle({ kind, order }: AutomationTarget): string {
  return `${automationKindWords[kind]} for ${repositoryName(order)}`;
}

/** What one sweep would do, for the Run now confirmation. */
export function runNowConsequence(kind: AutomationKind, order: ReviewOrder | QaOrder): string {
  const repo = repositoryName(order);
  if (kind === "qa") {
    return `Checks ${repo} now instead of waiting for the next interval. Each observed draft that became ready for review starts AI Manual QA, which spends tokens.`;
  }
  const review = order as ReviewOrder;
  const perCheck = review.caps?.max_reviews_per_sweep ?? defaultReviewsPerCheck;
  const outcome = review.mode === "post" ? `posts findings to ${forgeWord(review.forge)}` : "records findings without posting them";
  return `Checks ${repo} now instead of waiting for the next interval. It starts up to ${plural(perCheck, "review")} of eligible changes; each spends tokens and ${outcome}.`;
}

/** What a repository path looks like on a forge: GitHub names owner/name, GitLab group/project. */
export function repositoryPlaceholder(forge: string | undefined): string {
  return forge === "gitlab" ? "group/project" : "owner/name";
}

/**
 * Why a repository path cannot be saved, or undefined when it can. The same rule as the pack's order checker
 * (lib/orders.sh, lib/qa-orders.sh), so the wizard refuses what saving would refuse.
 */
export function repositoryProblem(forge: string | undefined, repository: string): string | undefined {
  const path = repository.trim();
  if (!path) return "Enter the repository path.";
  const segments = path.split("/");
  if (!/^[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.-]+)+$/.test(path) || segments.some(s => s === "." || s === "..") || path.endsWith(".git")) {
    return `Use ${repositoryPlaceholder(forge)}: letters, digits, '.', '_' and '-' between slashes, without .git or a URL.`;
  }
  if (forge !== "gitlab" && segments.length !== 2) return "On GitHub a repository is owner/name.";
  return undefined;
}

/** Why a rig name cannot be saved, or undefined when it can (an empty one is allowed). Same rule as the order checker. */
export function rigNameProblem(rig: string | undefined): string | undefined {
  const name = rig ?? "";
  return !name || /^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(name) ? undefined : "Use the name of a bound rig: letters, digits, - and _.";
}

/** A rule's name without its kind prefix, as the wizard asks for it: "widgets" for review-widgets. */
export function shortOrderName(kind: AutomationKind, name: string): string {
  const prefix = kind === "review" ? "review-" : "qa-";
  return name.startsWith(prefix) ? name.slice(prefix.length) : name;
}

/** A rule's own page, or one of its views. */
export function ruleHref(name: string, view?: "settings" | "edit"): string {
  return `#/automations/rules/${encodeURIComponent(name)}${view ? "/" + view : ""}`;
}
