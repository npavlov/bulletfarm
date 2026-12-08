import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RunVerification } from "./RunVerification";

afterEach(() => vi.unstubAllGlobals());

const run = { id: "feature-one", kind: "feature" as const, title: "Export", status: "open", owned: true, progress: { closed: 0, total: 2 } };

it("groups attempts by unit with result words and shows each attempt's output on request", async () => {
  const user = userEvent.setup();
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [], gates: [
    { id: "api-1", step: "test", unit: "api", attempt: 1, status: "closed", outcome: "fail", stdout: "first verification failed" },
    { id: "api-2", step: "test", unit: "api", attempt: 2, status: "closed", outcome: "error", stderr: "runner unavailable", truncated: true },
    { id: "ui-1", step: "test", unit: "ui", attempt: 1, status: "closed", outcome: "pass", stdout: "ui passed" },
  ] }} />);
  const api = screen.getByRole("region", { name: "Gate attempts for api" });
  expect(within(api).getAllByRole("row")).toHaveLength(3);
  expect(within(api).getByText("Failed")).toHaveAttribute("data-tone", "bad");
  expect(within(api).getByText("Could not run")).toBeVisible();
  // The latest failed attempt's output is shown first.
  expect(screen.getByText("runner unavailable")).toBeVisible();
  expect(screen.getByText("[output truncated]")).toBeVisible();
  expect(screen.queryByText("first verification failed")).toBeNull();
  await user.click(within(api).getByRole("button", { name: "Show output" }));
  expect(screen.getByText("first verification failed")).toBeVisible();
  const ui = screen.getByRole("region", { name: "Gate attempts for ui" });
  expect(within(ui).getByText("Passed")).toHaveAttribute("data-tone", "ok");
  await user.click(within(ui).getByRole("button", { name: "Show output" }));
  expect(screen.getByText("ui passed")).toBeVisible();
});

it("puts the pending gate's decision in the panel and marks it as waiting for you", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [], gates: [
    { id: "api-2", step: "test", unit: "api", attempt: 2, status: "open", controlId: "iteration-2" },
  ] }} />);
  const panel = screen.getByRole("region", { name: "Verification" });
  expect(within(panel).getByText("Waiting for you")).toHaveAttribute("data-tone", "bad");
  expect(within(panel).getByRole("button", { name: "Retry gate…" })).toBeVisible();
  expect(within(panel).getByRole("button", { name: "Skip gate…" })).toBeVisible();
});

it("explains an empty verification history", () => {
  renderWithToasts(<RunVerification run="feature-one" onChange={vi.fn()} detail={{ run, units: [] }} />);
  expect(screen.getByRole("heading", { name: "No checks yet" })).toBeVisible();
});
