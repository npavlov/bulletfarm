import { render, screen, within } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { RunTokens } from "./RunTokens";

afterEach(() => vi.unstubAllGlobals());

const group = (key: string, tokens: number, costMicrousd: number | null, sessionOverhead = false) =>
  ({ key, label: key, track: "pipeline", sessionOverhead, tokens, input: tokens / 2, output: tokens / 2, cacheRead: 0, cacheWrite: 0, costMicrousd, unpriced: costMicrousd == null ? 1 : 0 });

it("reads this run's usage by role, model, effort and unit when opened", async () => {
  const fetch = vi.fn(async (url: string) => Response.json(
    url.includes("group=role") ? [group("architect", 3000, 1_500_000), group("hand", 1000, null)]
      : url.includes("group=model") ? [group("strong-model", 4000, 1_500_000)]
        : url.includes("group=effort") ? [group("high", 3000, 1_500_000), { ...group("", 1000, null), label: "Not recorded" }]
          : [group("encoder", 4000, 1_500_000)]));
  vi.stubGlobal("fetch", fetch);
  render(<RunTokens run="demo-1" detail={{ run: { id: "demo-1", kind: "feature", title: "Export", status: "open", owned: true, progress: { closed: 0, total: 0 } }, units: [], tokens: 4000 }} />);
  const roles = await screen.findByRole("table", { name: "Tokens by role" });
  expect(within(roles).getByText("Architect")).toBeVisible();
  expect(within(roles).getByText("Unpriced")).toBeVisible();
  expect(screen.getByRole("table", { name: "Tokens by model" })).toHaveTextContent("strong-model");
  expect(screen.getByRole("table", { name: "Tokens by unit" })).toHaveTextContent("encoder");
  const efforts = screen.getByRole("table", { name: "Tokens by reasoning effort" });
  expect(within(efforts).getByText("high")).toBeVisible();
  expect(within(efforts).getByText("Not recorded")).toBeVisible();
  expect(screen.getByText("$1.50+")).toBeVisible();
  expect(fetch.mock.calls.map(([url]) => url)).toEqual([
    "/api/v1/usage?group=role&run=demo-1", "/api/v1/usage?group=model&run=demo-1", "/api/v1/usage?group=effort&run=demo-1",
    "/api/v1/usage?group=unit&run=demo-1",
  ]);
});

it("says a run with no recorded usage is not measured, as Details does, rather than reporting zero", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json([])));
  render(<RunTokens run="demo-2" detail={{ run: { id: "demo-2", kind: "feature", title: "Export", status: "open", owned: true, progress: { closed: 0, total: 0 } }, units: [] }} />);
  expect(await screen.findByText("Not measured")).toBeVisible();
  expect(screen.getByText("No agent response has been recorded for this run.")).toBeVisible();
  expect(screen.queryByText("0")).toBeNull();
  expect(screen.queryByText("Cost")).toBeNull();
  expect(screen.queryByText("Unpriced responses")).toBeNull();
  expect(screen.queryByRole("table")).toBeNull();
});

it("lists a role's session overhead on its own line, counted in the run's tokens", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json(url.includes("group=role")
    ? [group("reviewer", 3000, 1_000_000), group("reviewer", 500, 200_000, true)] : [])));
  render(<RunTokens run="rv-1" detail={{ run: { id: "rv-1", kind: "review", title: "Review", status: "open", owned: true, progress: { closed: 0, total: 0 } }, units: [] }} />);
  const roles = await screen.findByRole("table", { name: "Tokens by role" });
  expect(within(roles).getByText("Reviewer")).toBeVisible();
  expect(within(roles).getByText("Reviewer · session overhead")).toBeVisible();
  expect(screen.getByText("3,500")).toBeVisible();
});

it("says the control center could not be reached in words, and adds no banner while the page already says so", async () => {
  const detail = { run: { id: "demo-3", kind: "feature" as const, title: "Export", status: "open", owned: true, progress: { closed: 0, total: 0 } }, units: [] };
  const fetch = vi.fn(async (): Promise<Response> => { throw new TypeError("Failed to fetch"); });
  vi.stubGlobal("fetch", fetch);
  const { rerender } = render(<RunTokens run="demo-3" detail={detail} />);
  expect(await screen.findByRole("alert")).toHaveTextContent("The control center could not be reached.");
  // The browser's own words stay under Technical details.
  expect(screen.getByText("Failed to fetch")).not.toBeVisible();

  rerender(<RunTokens run="demo-3" detail={detail} pageProblem />);
  expect(screen.queryByRole("alert")).toBeNull();
  expect(screen.getByText("Token usage is read again once the control center answers.")).toBeVisible();

  // Once the page reads the run again, so does the tab.
  fetch.mockImplementation(async () => Response.json([]));
  const calls = fetch.mock.calls.length;
  rerender(<RunTokens run="demo-3" detail={detail} />);
  expect(await screen.findByText("Not measured")).toBeVisible();
  expect(fetch.mock.calls.length).toBeGreaterThan(calls);
});
