import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RunVerification } from "./RunVerification";

afterEach(() => vi.unstubAllGlobals());

const run = { id: "feature-one", kind: "feature" as const, title: "Export", status: "open", owned: true, progress: { closed: 0, total: 2 } };

it("groups attempts by unit with result words and shows each attempt's output only on request", async () => {
  const user = userEvent.setup();
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [], gates: [
    { id: "api-1", step: "test", unit: "api", attempt: 1, status: "closed", outcome: "fail", stdout: "first verification failed" },
    { id: "api-2", step: "test", unit: "api", attempt: 2, status: "closed", outcome: "error", stderr: "runner unavailable", truncated: true },
    { id: "api-3", step: "test", unit: "api", attempt: 3, status: "closed", outcome: "pass" },
    { id: "ui-1", step: "test", unit: "ui", attempt: 1, status: "closed", outcome: "pass", stdout: "ui passed" },
  ] }} />);
  const api = screen.getByRole("region", { name: "Gate attempts: Unit api" });
  expect(within(api).getAllByRole("row")).toHaveLength(4);
  expect(within(api).getByText("Failed")).toHaveAttribute("data-tone", "bad");
  expect(within(api).getByText("Could not run")).toBeVisible();
  // Nothing is expanded until asked for; an attempt without output says so the same way every time.
  expect(screen.queryByRole("log")).toBeNull();
  expect(within(api).getAllByRole("button", { name: "Show output" })).toHaveLength(2);
  expect(within(within(api).getAllByRole("row")[3] as HTMLElement).getAllByRole("cell").at(-1)).toHaveTextContent(/^—$/);
  await user.click(within(api).getAllByRole("button", { name: "Show output" })[1] as HTMLElement);
  expect(screen.getByRole("log", { name: "Unit api · Test, attempt 2" })).toHaveTextContent("runner unavailable");
  expect(screen.getByText("[output truncated]")).toBeVisible();
  await user.click(within(api).getByRole("button", { name: "Hide output" }));
  expect(screen.queryByRole("log")).toBeNull();
  const ui = screen.getByRole("region", { name: "Gate attempts: Unit ui" });
  expect(within(ui).getByText("Passed")).toHaveAttribute("data-tone", "ok");
  await user.click(within(ui).getByRole("button", { name: "Show output" }));
  expect(screen.getByText("ui passed")).toBeVisible();
});

it("keeps the server's recorded order, names steps in stage words and tells repeated rounds apart", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [], gates: [
    { id: "c", step: "clarify", attempt: 1, round: 1, status: "closed", outcome: "pass", recordedAt: "2026-01-02T09:00:00Z" },
    { id: "p1", step: "plan", attempt: 1, round: 1, status: "closed", outcome: "pass", recordedAt: "2026-01-02T09:30:00Z" },
    { id: "r1", step: "review", attempt: 1, round: 1, status: "closed", outcome: "fail", recordedAt: "2026-01-02T10:00:00Z" },
    { id: "p2", step: "plan", attempt: 1, round: 2, status: "closed", outcome: "pass", recordedAt: "2026-01-02T11:00:00Z" },
    { id: "r2", step: "review", attempt: 1, round: 2, status: "closed", outcome: "pass", recordedAt: "2026-01-02T12:00:00Z" },
    { id: "i1", step: "integrate", attempt: 1, round: 1, status: "closed", outcome: "error", recordedAt: "2026-01-02T14:00:00Z" },
  ] }} />);
  const table = screen.getByRole("region", { name: "Gate attempts: Run checks" });
  const steps = within(table).getAllByRole("row").slice(1).map(row => within(row).getAllByRole("cell")[0]?.textContent);
  expect(steps).toEqual(["Questions", "Design, round 1", "Design review, round 1", "Design, round 2", "Design review, round 2", "Integrate"]);
  expect(screen.queryByText("Unit")).toBeNull();
  expect(screen.getByRole("region", { name: "Run checks" })).toBeVisible();
});

it("puts the pending gate's decision in the panel, opens its output and marks it as waiting for you", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [], gates: [
    { id: "api-2", step: "test", unit: "api", attempt: 2, status: "open", controlId: "iteration-2", stderr: "suite failed" },
  ] }} />);
  const panel = screen.getByRole("region", { name: "Unit api" });
  expect(within(panel).getByText("Waiting for you")).toHaveAttribute("data-tone", "bad");
  expect(within(panel).getByRole("button", { name: "Retry gate…" })).toBeVisible();
  expect(within(panel).getByRole("button", { name: "Skip gate…" })).toBeVisible();
  expect(screen.getByRole("log", { name: "Unit api · Test, attempt 2" })).toHaveTextContent("suite failed");
});

it("states what the final gate verified, why a check was skipped and what was left to Manual QA", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [],
    gates: [{ id: "i1", step: "integrate", attempt: 1, status: "closed", outcome: "pass" }],
    verification: { head: "0123456789abcdef0123", recordedAt: "2026-01-02T03:04:05Z", commands: [
      { name: "test", command: "./scripts/check", final: false, advisory: false, checkResult: "passed", exitCode: 0 },
      { name: "final_checks.integration", command: "./scripts/integration", final: true, advisory: false, verifies: "Database migrations", checkResult: "passed", exitCode: 0 },
      { name: "final_checks.contract", command: "./scripts/contract", final: true, advisory: true, verifies: "The API contract", checkResult: "skipped", reason: "prerequisite ./ready failed (exit 1)" },
    ], manualQa: [{ criterion: "Export opens in a browser", reason: "needs a browser" }] } }} />);
  const commands = screen.getByRole("region", { name: "Final verification commands" });
  const rows = within(commands).getAllByRole("row").slice(1);
  expect(rows).toHaveLength(3);
  expect(within(rows[0] as HTMLElement).getByText("Project check")).toBeVisible();
  expect(within(rows[1] as HTMLElement).getByText("Database migrations")).toBeVisible();
  expect(within(rows[1] as HTMLElement).getByText("Passed")).toHaveAttribute("data-tone", "ok");
  expect(within(rows[2] as HTMLElement).getByText("Skipped")).toHaveAttribute("data-tone", "wait");
  expect(within(rows[2] as HTMLElement).getByText("Advisory · prerequisite ./ready failed (exit 1)")).toBeVisible();
  const left = screen.getByRole("region", { name: "Left to Manual QA" });
  expect(within(left).getByText("final_checks.contract — The API contract")).toBeVisible();
  expect(within(left).getByText("Export opens in a browser")).toBeVisible();
  // A record without criteria says so instead of implying they were verified.
  expect(screen.getByText("What verified each acceptance criterion was not recorded for this run.")).toBeVisible();
  expect(screen.queryByRole("region", { name: "Acceptance criteria" })).toBeNull();
  // The gate attempts still follow.
  expect(screen.getByRole("region", { name: "Gate attempts: Run checks" })).toBeVisible();
});

it("shows for each acceptance criterion what verified it, or that it was left to Manual QA or not recorded", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [],
    verification: { head: "0123456789abcdef0123", commands: [
      { name: "test", command: "./scripts/check", final: false, advisory: false, checkResult: "passed", exitCode: 0,
        reason: "not run again: it passed on the same files at 2026-01-02 02:04 UTC, in the gate of demo-1" },
    ], criteria: [
      { criterion: "Totals are exported", unit: "api", criterionState: "verified", verifiedBy: [
        { role: "tester", command: "test", tests: ["TestTotals"] }, { role: "implementer", command: "lint" }] },
      { criterion: "Export opens in a browser", criterionState: "manual_qa", reason: "needs a browser" },
      { criterion: "Old criterion", criterionState: "not_recorded" },
    ], manualQa: [{ criterion: "Export opens in a browser", reason: "needs a browser" }] } }} />);
  // A result that is an earlier gate's says so.
  expect(within(screen.getByRole("region", { name: "Final verification commands" })).getByText(/^not run again: .* in the gate of demo-1$/)).toBeVisible();
  const rows = within(screen.getByRole("region", { name: "Acceptance criteria" })).getAllByRole("row").slice(1) as HTMLElement[];
  expect(rows).toHaveLength(3);
  expect(within(rows[0] as HTMLElement).getByText("Verified")).toHaveAttribute("data-tone", "ok");
  expect(rows[0]).toHaveTextContent("Unit api");
  expect(rows[0]).toHaveTextContent("test · TestTotals · Tester");
  expect(rows[0]).toHaveTextContent("lint · Hand");
  expect(within(rows[1] as HTMLElement).getByText("Left to Manual QA")).toHaveAttribute("data-tone", "wait");
  expect(rows[1]).toHaveTextContent("needs a browser");
  expect(within(rows[2] as HTMLElement).getByText("Not recorded")).toHaveAttribute("data-tone", "idle");
  // The criterion's own row says it; the Manual QA table does not repeat it.
  expect(screen.queryByRole("region", { name: "Left to Manual QA" })).toBeNull();
});

it("explains an empty verification history", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [] }} />);
  expect(screen.getByRole("heading", { name: "No checks yet" })).toBeVisible();
});

it("lists the acceptance criteria the operator changed with their originals", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [],
    criteriaChanges: [{ original: "Every row is exported", changed: "The first 500 rows are exported", round: 2 }],
    verification: { head: "abc", commands: [], criteria: [], manualQa: [] } }} />);
  const row = within(screen.getByRole("region", { name: "Changed acceptance criteria" })).getAllByRole("row")[1];
  expect(row).toHaveTextContent("Every row is exported");
  expect(row).toHaveTextContent("The first 500 rows are exported");
});
