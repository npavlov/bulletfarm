import { render, screen, within } from "@testing-library/react";
import { expect, it } from "vitest";
import { RunProgress } from "./RunProgress";

const run = { id: "feature-one", kind: "feature", title: "Feature: Export", status: "open", owned: true, progress: { closed: 1, total: 2 },
  source: "specs/export", target: "main", createdAt: "2026-12-08T10:00:00Z" } as const;

it("shows units with words for their state and the run's facts without raw enum values", () => {
  render(<RunProgress tokensHref="#/runs/feature-one/tokens" detail={{
    run, flow: "full", mode: "manual", baseCommit: "f0d67ba1234567", tokens: 1204331, cacheReadTokens: 1200000,
    proposalUrl: "https://github.com/example/widgets/pull/7",
    units: [
      { id: "u1", runId: "feature-one", title: "Encode rows", status: "closed", type: "task", implementationRole: "backend", tester: true },
      { id: "u2", runId: "feature-one", title: "Download button", status: "in_progress", type: "task", implementationRole: "frontend", tester: false },
    ],
  }} />);
  const units = screen.getByRole("region", { name: "Run units" });
  expect(within(units).getByText("Done")).toHaveAttribute("data-tone", "ok");
  expect(within(units).getByText("In progress")).toHaveAttribute("data-tone", "wait");
  expect(within(units).getByText("Backend")).toBeVisible();
  expect(within(units).getByText("Omitted")).toBeVisible();
  const details = screen.getByRole("region", { name: "Details" });
  expect(details).toHaveTextContent("Full (Architect, then hands)");
  expect(details).toHaveTextContent("Manual approval");
  expect(details).toHaveTextContent("main @ f0d67ba");
  expect(details).toHaveTextContent("4,331");
  expect(within(details).getByRole("link", { name: /Open pull or merge request/ })).toHaveAttribute("href", "https://github.com/example/widgets/pull/7");
  expect(within(details).getByRole("link", { name: "by role, model and step" })).toHaveAttribute("href", "#/runs/feature-one/tokens");
  expect(details).not.toHaveTextContent(/\bmanual\b|\bfull\b/);
});

it("says what is missing instead of leaving rows blank", () => {
  render(<RunProgress detail={{ run: { ...run, kind: "feature" }, units: [] }} />);
  expect(screen.getByText(/No units yet/)).toBeVisible();
  expect(screen.getByRole("region", { name: "Details" })).toHaveTextContent("Not yet published");
  expect(screen.getByRole("region", { name: "Details" })).toHaveTextContent("Not measured");
});

it("shows the server's lifecycle stages with the current one marked", () => {
  render(<RunProgress detail={{
    run, units: [],
    stages: [
      { id: "design", label: "Design", state: "done", detail: "revision 2" },
      { id: "approval", label: "Approval", state: "waiting" },
      { id: "implement", label: "Implement", state: "pending" },
    ],
  }} />);
  const stages = screen.getByRole("list", { name: "Run stages" });
  const items = within(stages).getAllByRole("listitem");
  expect(items).toHaveLength(3);
  expect(items[0]).toHaveTextContent("revision 2");
  expect(items[1]).toHaveAttribute("aria-current", "step");
  expect(items[1]).toHaveTextContent("needs you");
});

it("leaves design approval out of a direct run's facts", () => {
  render(<RunProgress detail={{ run, flow: "direct", mode: "manual", units: [] }} />);
  const details = screen.getByRole("region", { name: "Details" });
  expect(details).toHaveTextContent("Direct (Solo implements the spec)");
  expect(details).not.toHaveTextContent("Design approval");
  expect(details).not.toHaveTextContent("Manual approval");
});

it("shows what applies to AI Manual QA: no units placeholder, the source feature's title and no blank revision", () => {
  const qaRun = { id: "demo-slr", kind: "qa", title: "Manual QA: csv-export", status: "in_progress", owned: true, progress: { closed: 0, total: 0 }, sourceRunId: "demo-xsr" } as const;
  render(<RunProgress detail={{ run: qaRun, units: [], qa: { sourceRunId: "demo-xsr", qaRunId: "demo-slr", headSha: "", state: "running" } }} />);
  expect(screen.queryByText(/No units yet/)).toBeNull();
  expect(screen.queryByRole("region", { name: /units|steps/i })).toBeNull();
  const details = screen.getByRole("region", { name: "Details" });
  expect(within(details).getByRole("link", { name: /^csv-export \(\s*demo-xsr\s*\)$/ })).toHaveAttribute("href", "#/runs/demo-xsr");
  expect(details).not.toHaveTextContent("Tested revision");
});

it("shows what applies to Code Review: its steps when recorded and no blank revision or automation", () => {
  const reviewRun = { id: "demo-sdo", kind: "review", title: "Review example/widgets #7", status: "open", owned: false, progress: { closed: 1, total: 1 }, source: "example/widgets #7" } as const;
  const review = { orderName: "", forge: "github", repository: "example/widgets", changeNumber: 7, headSha: "", lanes: [], findings: [] } as const;
  const { rerender } = render(<RunProgress detail={{ run: reviewRun, units: [], review: { ...review, lanes: [], findings: [] } }} />);
  expect(screen.queryByText(/No units yet/)).toBeNull();
  const details = screen.getByRole("region", { name: "Details" });
  expect(details).toHaveTextContent("example/widgets #7");
  expect(details).not.toHaveTextContent("Reviewed revision");
  expect(details).not.toHaveTextContent("Automation");
  rerender(<RunProgress detail={{ run: reviewRun, review: { ...review, lanes: [], findings: [], headSha: "abcdef1234567", orderName: "review-widgets" },
    units: [{ id: "t", runId: "demo-sdo", title: "Select lanes", status: "closed", type: "triage" }] }} />);
  expect(within(screen.getByRole("region", { name: "Code Review steps" })).getByText("Select lanes")).toBeVisible();
  expect(screen.getByRole("region", { name: "Details" })).toHaveTextContent("abcdef1");
  expect(screen.getByRole("region", { name: "Details" })).toHaveTextContent("review-widgets");
});

it.each([
  ["Manual QA: Feature: csv-export"],
  ["AI Manual QA: csv-export"],
])("names the source feature of a QA run titled %j by its title", (title) => {
  render(<RunProgress detail={{
    run: { id: "qa-one", kind: "qa", title, status: "open", owned: true, progress: { closed: 0, total: 0 }, source: "Feature csv-export" },
    units: [], qa: { sourceRunId: "demo-ay5", qaRunId: "qa-one", headSha: "", state: "running" },
  }} />);
  const details = screen.getByRole("region", { name: "Details" });
  expect(within(details).getByRole("link", { name: /^csv-export \(\s*demo-ay5\s*\)/ })).toHaveAttribute("href", "#/runs/demo-ay5");
});
