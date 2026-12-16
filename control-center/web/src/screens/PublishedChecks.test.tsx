import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../test/a11y";
import { renderWithToasts } from "../test/render";
import type { RunChecks } from "./changeChecks";
import { RunDetail } from "./RunDetail";
import { RunsList } from "./RunsList";

const head = "a".repeat(40);
const readAt = new Date(Date.now() - 60_000).toISOString();
const run = { id: "demo-1", kind: "feature", title: "Feature: export", status: "closed", owned: true, progress: { closed: 1, total: 1 },
  source: "specs/export", publishedHead: head, nextAction: { state: "completed", currentStep: "Draft" } };
const detail = { run, units: [], flow: "direct", phase: "draft", proposalUrl: "https://github.com/example-org/widgets/pull/7", publishedHead: head };
const failing: RunChecks = {
  runId: "demo-1", readAt, headSha: head, changeHeadSha: head, checksState: "failed",
  counts: { passed: 1, failed: 2, running: 0, skipped: 0, unknown: 0 },
  checks: [
    { id: "gitlab-job:2", name: "lint", group: "test", changeCheckState: "failed", result: "timed_out", required: true, url: "https://example.org/jobs/2", detail: "2 issues" },
    { id: "gitlab-job:3", name: "audit", changeCheckState: "failed", result: "failed", required: false, mayFail: true },
    { id: "gitlab-job:1", name: "test", changeCheckState: "passed", required: true, url: "https://example.org/jobs/1" },
  ],
};
const unread = (kind: string, message: string): RunChecks =>
  ({ runId: "demo-1", readAt, headSha: head, checksState: "unknown", checks: [], unavailable: { kind, message } });

afterEach(() => {
  vi.unstubAllGlobals();
  window.history.replaceState(null, "", "/");
});

function stub(checks: RunChecks | Response) {
  const fetch = vi.fn(async (url: string) => {
    if (url.includes("/checks")) return checks instanceof Response ? checks.clone() : Response.json(checks);
    if (url.endsWith("/questions")) return Response.json({ questions: [] });
    if (url.endsWith("/rework")) return Response.json({ phase: "implementing" });
    if (url.endsWith("/update")) return Response.json({ runId: "demo-1", target: "main", worktree: true, changeState: "open",
      update: { available: false, reason: "It is up to date." }, localBuild: { available: false, reason: "The profile has no local build." } });
    return Response.json(detail);
  });
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

it("does not show a harvested run whose checks fail as finished, and names the checks", async () => {
  stub(failing);
  renderWithToasts(<RunDetail id="demo-1" view="progress" />);
  expect(await screen.findByText("The draft pull or merge request is published, but a check fails on it: lint.")).toBeVisible();
  for (const word of screen.getAllByText("Checks failing")) expect(word).toBeVisible();
  expect(screen.queryByText("Harvested")).toBeNull();
  expect(screen.getByRole("link", { name: "Show checks" })).toHaveAttribute("href", "#/runs/demo-1/verification");
});

it("lists every check of the published revision with its link and sends the failing ones to rework on request", async () => {
  const user = userEvent.setup();
  const fetch = stub(failing);
  const { container } = renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  const table = await screen.findByRole("table", { name: "Check results" });
  const rows = within(table).getAllByRole("row").slice(1);
  expect(within(rows[0] as HTMLElement).getByRole("link", { name: /lint/ })).toHaveAttribute("href", "https://example.org/jobs/2");
  expect(within(rows[0] as HTMLElement).getByText("Timed out")).toHaveAttribute("data-tone", "bad");
  expect(within(rows[0] as HTMLElement).getByText("Required")).toBeVisible();
  expect(within(rows[1] as HTMLElement).getByText("Allowed to fail")).toBeVisible();
  expect(screen.getByText(/2 failed, 1 passed/)).toBeVisible();
  await expectNoA11yViolations(container);
  await user.click(screen.getByRole("button", { name: "Rework with these…" }));
  const dialog = screen.getByRole("dialog", { name: "Rework" });
  expect(within(dialog).getByRole("checkbox", { name: /Include the failing check/ })).toBeChecked();
  // Nothing starts until the operator sends it.
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/rework"))).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/rework", expect.objectContaining({
    body: JSON.stringify({ note: "Make the failing checks on the published change pass.", failingChecks: true }),
  }));
});

it("leaves the failing checks out of an ordinary rework unless the operator includes them", async () => {
  const user = userEvent.setup();
  const fetch = stub(failing);
  renderWithToasts(<RunDetail id="demo-1" view="progress" />);
  await screen.findByText(/a check fails on it/);
  await user.click(screen.getByRole("button", { name: "Rework…" }));
  const dialog = screen.getByRole("dialog", { name: "Rework" });
  expect(within(dialog).getByRole("checkbox", { name: /Include the failing check/ })).not.toBeChecked();
  await user.type(within(dialog).getByRole("textbox", { name: /Feedback/ }), "Rename it.");
  await user.click(within(dialog).getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/rework", expect.objectContaining({ body: JSON.stringify({ note: "Rename it." }) }));
});

it.each([
  ["none", { ...failing, checksState: "none", counts: undefined, checks: [] }, "None reported", /reports no checks for it/],
  ["running", { ...failing, checksState: "running", checks: [] }, "Running", /checks are still running/],
  ["passed", { ...failing, checksState: "passed", checks: [] }, "Passed", /its checks passed/],
  ["a missing permission", unread("auth", "not authorized: checks"), "Unknown", /Whether its checks pass is unknown/],
  ["a rate limit", unread("rate_limited", "try later"), "Unknown", /Whether its checks pass is unknown/],
] as [string, RunChecks, string, RegExp][])("says %s in its own words", async (_name, checks, word, sentence) => {
  stub(checks);
  renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText(sentence)).toBeVisible();
  expect(screen.getByText(word)).toBeVisible();
  if (word !== "Passed") expect(screen.queryByText("Passed")).toBeNull();
});

it("does not use an answer for another revision, and says when the read itself failed", async () => {
  stub({ ...failing, checksState: "passed", headSha: "b".repeat(40) });
  const view = renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText("Reading the change's checks")).toBeVisible();
  expect(screen.queryByText("Passed")).toBeNull();
  view.unmount();
  stub(Response.json({ error: "gc_unavailable", message: "Gas City could not be read." }, { status: 502 }));
  renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText("Gas City could not be read.")).toBeVisible();
});

it("marks harvested runs with their checks from one read beside the list", async () => {
  window.history.replaceState(null, "", "/#/runs?tab=harvest");
  const row = (id: string, extra = {}) => ({ ...run, id, title: `Feature: ${id}`, ...extra });
  const runs = [row("red"), row("green"), row("dark"), row("old"), row("gone", { publishedHead: undefined, nextAction: { state: "blocked", currentStep: "Run aborted" } })];
  const state = (runId: string, checksState: string, reason?: string) => ({ runId, headSha: head, checksState, reason });
  let answer: (response: Response) => void = () => {};
  const fetch = vi.fn((url: string) => url === "/api/v1/run-checks" ? new Promise<Response>(resolve => { answer = resolve; })
    : Promise.resolve(Response.json({ runs: url.includes("scope=finished") ? runs : [] })));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<RunsList query="tab=harvest" />);
  // The list is there before the forge answers.
  const table = await screen.findByRole("table", { name: "Finished runs" });
  expect((await within(table).findAllByText("Reading")).length).toBe(4);
  answer(Response.json({ readAt, omitted: 1, runs: [state("red", "failed"), state("green", "passed"), state("dark", "unknown", "rate limited on POST graphql")] }));
  await within(table).findByText("Failing");
  const cells = (id: string) => within(within(table).getByRole("link", { name: id }).closest("tr") as HTMLElement);
  expect(cells("red").getByText("Checks failing")).toHaveAttribute("data-tone", "bad");
  expect(cells("red").queryByText("Harvested")).toBeNull();
  expect(cells("green").getByText("Passed")).toBeVisible();
  expect(cells("dark").getByText("Unknown")).toBeVisible();
  expect(cells("old").getByText("Not read")).toBeVisible();
  expect(cells("gone").queryByText("Not read")).toBeNull();
  expect(screen.getByText(/Some drafts' checks could not be read/)).toBeVisible();
  expect(fetch.mock.calls.filter(([url]) => url.includes("checks"))).toHaveLength(1);
});
