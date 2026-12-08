import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { RunSpend, Spend } from "./Spend";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

const row = { track: "Code Review", tokens: 13, input: 13, output: 0, cacheRead: 0, cacheWrite: 0, unpriced: 1, costMicrousd: null };

function stub() {
  const fetch = vi.fn(async (url: string) => {
    const params = new URL(url, "http://localhost").searchParams;
    const group = params.get("group");
    if (group === "run") return Response.json([{ ...row, key: "review-7", label: "example/repo #7" }]);
    if (group === "unit" && params.get("run") === "review-7") return Response.json([{ ...row, key: "triage", label: "Triage assignment" }]);
    return Response.json([{ ...row, key: "2026-01-01", label: "2026-01-01", costMicrousd: 2_500_000, unpriced: 0 }]);
  });
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

it("keeps the breakdown in the address and links a run to its own spend page", async () => {
  const fetch = stub();
  const user = userEvent.setup();
  window.location.hash = "/guzzoline/spend";
  const view = render(<Spend query="" />);
  expect(await screen.findByText("$2.50", { selector: "td" })).toBeVisible();
  expect(screen.getByText("0 %")).toBeVisible();
  await user.selectOptions(screen.getByLabelText("Break down by"), "run");
  expect(window.location.hash).toBe("#/guzzoline/spend?by=run");
  view.rerender(<Spend query="by=run" />);
  expect(await screen.findByRole("link", { name: "example/repo #7" })).toHaveAttribute("href", "#/guzzoline/runs/review-7");
  expect(screen.getByText("Unpriced", { selector: "td" })).toBeVisible();
  expect(screen.getByRole("link", { name: "Add prices" })).toHaveAttribute("href", "#/guzzoline/prices");
  expect(fetch.mock.calls.map(([url]) => url)).toContain("/api/v1/usage?group=run");
});

it("shows one run's units with a back link to the run breakdown", async () => {
  stub();
  render(<RunSpend id="review-7" />);
  expect(await screen.findByRole("cell", { name: "Triage assignment" })).toBeVisible();
  expect(screen.getByRole("link", { name: "Back to Guzzoline" })).toHaveAttribute("href", "#/guzzoline/spend?by=run");
  expect(screen.getByRole("link", { name: "Open run" })).toHaveAttribute("href", "#/runs/review-7");
});
