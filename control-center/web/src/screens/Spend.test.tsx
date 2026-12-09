import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { RunSpend, Spend } from "./Spend";
import { spendRange, utcDay } from "./spendRange";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

const row = { track: "Code Review", sessionOverhead: false, tokens: 13, input: 13, output: 0, cacheRead: 0, cacheWrite: 0, unpriced: 1, costMicrousd: null };

function stub() {
  const fetch = vi.fn(async (url: string) => {
    const params = new URL(url, "http://localhost").searchParams;
    const group = params.get("group");
    if (group === "run") return Response.json([{ ...row, key: "review-7", label: "example/repo #7" }]);
    if (group === "unit" && params.get("run") === "review-7") return Response.json([{ ...row, key: "triage", label: "Triage assignment" },
      { ...row, key: "triage", label: "Triage assignment", sessionOverhead: true, tokens: 4 }]);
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

it("breaks spend down by reasoning effort and limits it to one effort through the address", async () => {
  const fetch = stub();
  const user = userEvent.setup();
  window.location.hash = "/guzzoline/spend";
  const view = render(<Spend query="by=effort" />);
  expect(await screen.findByRole("table", { name: "Spend by Reasoning effort" })).toBeVisible();
  await user.selectOptions(screen.getByLabelText("Effort"), "unrecorded");
  expect(window.location.hash).toBe("#/guzzoline/spend?by=effort&effort=unrecorded");
  view.rerender(<Spend query="by=model&effort=high" />);
  expect(await screen.findByText("All recorded · high effort")).toBeVisible();
  view.rerender(<Spend query="by=model&effort=unrecorded" />);
  expect(await screen.findByText("All recorded · effort not recorded")).toBeVisible();
  expect(fetch.mock.calls.map(([url]) => url)).toEqual(["/api/v1/usage?group=effort", "/api/v1/usage?group=model&effort=high", "/api/v1/usage?group=model&effort=unrecorded"]);
});

it("shows one run's units with a back link to the run breakdown", async () => {
  stub();
  render(<RunSpend id="review-7" />);
  expect(await screen.findByRole("cell", { name: "Triage assignment" })).toBeVisible();
  expect(screen.getByRole("cell", { name: "Triage assignment · session overhead" })).toBeVisible();
  expect(screen.getByRole("link", { name: "Back to Guzzoline" })).toHaveAttribute("href", "#/guzzoline/spend?by=run");
  expect(screen.getByRole("link", { name: "Open run" })).toHaveAttribute("href", "#/runs/review-7");
});

it("costs nothing recorded as nothing, not as unpriced", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json([])));
  render(<Spend query="" />);
  expect(await screen.findByText("Nothing recorded")).toBeVisible();
  expect(screen.getByText("$0.00")).toBeVisible();
  expect(screen.getAllByText("Unpriced")).toHaveLength(1); // the share-of-tokens label, not the cost
});

it("keeps the spend of a run that no longer exists, without a link to it", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url.startsWith("/api/v1/runs/")
    ? Response.json({ message: "No run with id \"review-7\"." }, { status: 404 })
    : Response.json([{ ...row, key: "triage", label: "Triage assignment" }])));
  render(<RunSpend id="review-7" />);
  expect(await screen.findByRole("cell", { name: "Triage assignment" })).toBeVisible();
  expect(await screen.findByText(/The run no longer exists/)).toBeVisible();
  expect(screen.queryByRole("link", { name: "Open run" })).toBeNull();
});

it("limits spend to a date range kept in the address", async () => {
  const fetch = stub();
  const user = userEvent.setup();
  window.location.hash = "/guzzoline/spend";
  const view = render(<Spend query="" />);
  expect(await screen.findByText("All recorded")).toBeVisible();
  await user.click(screen.getByRole("radio", { name: "7 days" }));
  expect(window.location.hash).toBe("#/guzzoline/spend?range=7d");
  view.rerender(<Spend query="range=7d" />);
  expect(await screen.findByText("Last 7 days (UTC)")).toBeVisible();
  const week = utcDay(new Date(), 6);
  expect(fetch.mock.calls.map(([url]) => url)).toContain(`/api/v1/usage?group=day&from=${week}`);

  await user.click(screen.getByRole("radio", { name: "Custom" }));
  expect(window.location.hash).toBe(`#/guzzoline/spend?range=custom&from=${week}&to=${utcDay(new Date())}`);
  view.rerender(<Spend query="range=custom&from=2026-12-01&to=2026-12-07" />);
  expect(await screen.findByText("2026-12-01 to 2026-12-07 (UTC)")).toBeVisible();
  expect(screen.getByLabelText("From (UTC)")).toHaveValue("2026-12-01");
  expect(screen.getByLabelText("To (UTC)")).toHaveAttribute("min", "2026-12-01");
  expect(fetch.mock.calls.map(([url]) => url)).toContain("/api/v1/usage?group=day&from=2026-12-01&to=2026-12-07");

  view.rerender(<Spend query="range=custom&from=2026-12-07&to=2026-12-01" />);
  expect(await screen.findByText("Choose a day on or after From.")).toBeVisible();
  expect(fetch.mock.calls.map(([url]) => url)).toContain("/api/v1/usage?group=day&from=2026-12-07");
});

it("reads a range from the address", () => {
  const now = new Date("2026-12-08T12:00:00Z");
  expect(spendRange(new URLSearchParams(""), now)).toEqual({ range: "all", words: "All recorded" });
  expect(spendRange(new URLSearchParams("range=30d"), now)).toMatchObject({ from: "2026-11-09", words: "Last 30 days (UTC)" });
  expect(spendRange(new URLSearchParams("range=custom&from=bad&to=2026-12-01"), now)).toMatchObject({ from: undefined, to: "2026-12-01" });
});
