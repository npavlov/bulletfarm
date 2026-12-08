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

it("explains an empty verification history", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [] }} />);
  expect(screen.getByRole("heading", { name: "No checks yet" })).toBeVisible();
});
