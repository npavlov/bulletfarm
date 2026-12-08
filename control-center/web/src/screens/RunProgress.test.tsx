import { render, screen, within } from "@testing-library/react";
import { expect, it } from "vitest";
import { RunProgress } from "./RunProgress";

const run = { id: "feature-one", kind: "feature", title: "Feature: Export", status: "open", owned: true, progress: { closed: 1, total: 2 },
  source: "specs/export", target: "main", createdAt: "2026-12-08T10:00:00Z" } as const;

it("shows units with words for their state and the run's facts without raw enum values", () => {
  render(<RunProgress tokensHref="#/runs/feature-one/tokens" detail={{
    run, flow: "full", mode: "manual", baseCommit: "f0d67ba1234567", tokens: 1204331,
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
  expect(details).toHaveTextContent("1,204,331");
  expect(within(details).getByRole("link", { name: /Open pull or merge request/ })).toHaveAttribute("href", "https://github.com/example/widgets/pull/7");
  expect(within(details).getByRole("link", { name: "by role and model" })).toHaveAttribute("href", "#/runs/feature-one/tokens");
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
