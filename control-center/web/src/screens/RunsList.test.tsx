import { act, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useEffect, useState } from "react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RUNS_VIEW_STORAGE_KEY } from "./runPreferences";
import { RunsList } from "./RunsList";

/** Re-renders the list from the hash, as App does. */
function Harness() {
  const [hash, setHash] = useState(window.location.hash);
  useEffect(() => {
    const onChange = () => setHash(window.location.hash);
    window.addEventListener("hashchange", onChange);
    return () => window.removeEventListener("hashchange", onChange);
  }, []);
  return <RunsList query={hash.split("?")[1] ?? ""} />;
}

const at = (minutes: number) => new Date(Date.now() - minutes * 60_000).toISOString();
const run = (id: string, extra: Record<string, unknown> = {}) => ({
  id, kind: "feature", title: `Feature: ${id}`, status: "open", owned: true, progress: { closed: 0, total: 0 }, source: `specs/${id}`, ...extra,
});
const step = (currentStep: string, minutes: number) => ({ state: "active", currentStep, waitingFor: "", advanceBy: "", lastTransitionAt: at(minutes) });

const openRuns = [
  run("claim-filter", { nextAction: step("Awaiting answers", 2) }),
  run("invoice-export", { nextAction: step("Awaiting approval", 6) }),
  run("receipt-retry", { nextAction: step("Implementing", 1), progress: { closed: 3, total: 5 }, stages: [
    { id: "design", label: "Design", state: "done" }, { id: "implement", label: "Implement", state: "current", detail: "3/5 units" },
    { id: "draft", label: "Draft", state: "pending" },
  ] }),
  run("audit-retention", { nextAction: step("Planning", 3) }),
  run("qa-calendar", { kind: "qa", title: "QA of team-calendar", status: "in_progress", source: "Feature team-calendar", nextAction: step("Manual qa running", 4) }),
];
const finished = [
  run("old-export", { status: "closed", publishedHead: "a".repeat(40), nextAction: { ...step("Draft", 30), state: "completed" } }),
  run("older-search", { status: "closed", nextAction: { ...step("Run aborted", 60), state: "blocked" } }),
];

beforeEach(() => {
  window.history.replaceState(null, "", "/#/runs");
});

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  window.history.replaceState(null, "", "/");
});

function stubRuns(extra?: (url: string, init?: RequestInit) => Response | undefined) {
  const fetch = vi.fn(async (url: string, init?: RequestInit) => extra?.(url, init)
    ?? Response.json(url.startsWith("/api/v1/runs?scope=finished") ? { runs: finished } : { runs: openRuns }));
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

it("opens on Needs you with one state-dependent action per row and words instead of raw states", async () => {
  stubRuns();
  renderWithToasts(<Harness />);
  const table = await screen.findByRole("table", { name: "Runs that need you" });
  expect(screen.getByRole("tab", { name: "Needs you 2", selected: true })).toBeVisible();
  expect(screen.getByRole("tab", { name: "Active 5" })).toBeVisible();
  // Harvest is read only when opened, so it shows no count yet.
  expect(screen.getByRole("tab", { name: "Harvest" })).toBeVisible();
  const rows = within(table).getAllByRole("row").slice(1);
  expect(rows).toHaveLength(2);
  expect(within(rows[0] as HTMLElement).getByText("Awaiting answers")).toHaveAttribute("data-tone", "wait");
  expect(within(rows[0] as HTMLElement).getByRole("link", { name: "claim-filter" })).toHaveAttribute("href", "#/runs/claim-filter");
  expect(within(rows[0] as HTMLElement).getByText("You: answer questions")).toBeVisible();
  expect(within(rows[0] as HTMLElement).getByRole("button", { name: "Answer" })).toBeVisible();
  expect(within(rows[0] as HTMLElement).getByText("2 min ago")).toBeVisible();
  expect(within(rows[1] as HTMLElement).getByRole("link", { name: "Review design" })).toHaveAttribute("href", "#/runs/invoice-export/design");
  expect(within(rows[1] as HTMLElement).getByText("You: approve design")).toBeVisible();
  expect(within(table).queryByText(/Feature:/)).toBeNull();
  expect(screen.queryByRole("heading", { name: /stat/i })).toBeNull();
});

it("orders Active by attention, then by last update, and opens other runs with Open", async () => {
  const user = userEvent.setup();
  stubRuns();
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: "Active 5" }));
  expect(window.location.hash).toBe("#/runs?tab=active");
  const table = screen.getByRole("table", { name: "Active runs" });
  const titles = within(table).getAllByRole("row").slice(1).map(row => within(row).getAllByRole("link")[0]?.textContent);
  expect(titles).toEqual(["claim-filter", "invoice-export", "receipt-retry", "audit-retention", "QA of team-calendar"]);
  const implementing = within(table).getAllByRole("row")[3] as HTMLElement;
  expect(within(implementing).getByText("Hands")).toBeVisible();
  // The detail's stages, compact: the stage the run is at in words, each stage named for assistive technology.
  const stages = within(implementing).getByRole("list", { name: "Stages of receipt-retry" });
  expect(within(stages).getAllByRole("listitem")).toHaveLength(3);
  expect(within(implementing).getByText("Implement 3/5 units")).toBeVisible();
  expect(within(table).getAllByRole("row")[1]).toHaveTextContent("—");
  expect(within(implementing).getByRole("link", { name: "Open" })).toHaveAttribute("href", "#/runs/receipt-retry");
  expect(within(table).getByText("QA agent")).toBeVisible();
});

it("answers a run's questions in place from its row", async () => {
  const user = userEvent.setup();
  const questions = { run_id: "claim-filter", phase: "awaiting_answers", flow: "full", mode: "ask", state: "waiting", role: "architect", path: "q.md",
    questions: [{ id: "q1", question: "Filter rejected claims too?", why: "Changes the query.", default: "No" }] };
  const fetch = stubRuns(url => url.endsWith("/questions") ? Response.json(questions)
    : url.endsWith("/answers") ? Response.json({ ...questions, state: "answered" }) : undefined);
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("button", { name: "Answer" }));
  const dialog = await screen.findByRole("dialog", { name: "Answer questions" });
  expect(await within(dialog).findByRole("textbox", { name: /Filter rejected claims too/ })).toBeVisible();
  await user.click(within(dialog).getByRole("button", { name: "Accept all defaults" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/claim-filter/answers", expect.objectContaining({ method: "POST" }));
  expect(await screen.findByText("Answers sent. The Architect continues.")).toBeVisible();
  expect(window.location.hash).toBe("#/runs");
});

it("keeps search, type and state filters in the URL and remembers them for a bare #/runs", async () => {
  const user = userEvent.setup();
  stubRuns();
  const view = renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: "Active 5" }));
  await user.selectOptions(screen.getByRole("combobox", { name: "Type" }), "qa");
  expect(window.location.hash).toBe("#/runs?tab=active&type=qa");
  const table = screen.getByRole("table", { name: "Active runs" });
  expect(within(table).getAllByRole("row")).toHaveLength(2);
  expect(screen.getByText("1 of 5 runs")).toBeVisible();
  await user.selectOptions(screen.getByRole("combobox", { name: "Type" }), "");
  await user.type(screen.getByRole("searchbox", { name: "Search runs" }), "invoice");
  expect(window.location.hash).toBe("#/runs?tab=active&q=invoice");
  expect(screen.getByRole("searchbox", { name: "Search runs" })).toHaveFocus();
  expect(within(screen.getByRole("table", { name: "Active runs" })).getAllByRole("row")).toHaveLength(2);
  expect(window.localStorage.getItem(RUNS_VIEW_STORAGE_KEY)).toBe("tab=active&q=invoice");

  await user.type(screen.getByRole("searchbox", { name: "Search runs" }), "-nothing");
  expect(screen.getByText("No runs match these filters.")).toBeVisible();
  await user.click(within(screen.getByRole("table", { name: "Active runs" })).getByRole("button", { name: "Clear filters" }));
  expect(window.location.hash).toBe("#/runs?tab=active");

  await user.type(screen.getByRole("searchbox", { name: "Search runs" }), "receipt");
  view.unmount();
  window.history.replaceState(null, "", "/#/runs");
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("searchbox", { name: "Search runs" })).toHaveValue("receipt");
  expect(window.location.hash).toBe("#/runs?q=receipt");
});

it("reads Harvest only when opened and offers QA of a harvested feature after confirming", async () => {
  const user = userEvent.setup();
  const fetch = stubRuns((_url, init) => init?.method === "POST" ? Response.json({ qaRunId: "qa-new", sourceRunId: "old-export", headSha: "a", state: "preparing" }) : undefined);
  renderWithToasts(<Harness />);
  await screen.findByRole("table", { name: "Runs that need you" });
  expect(fetch.mock.calls.some(([url]) => url.includes("scope=finished"))).toBe(false);
  await user.click(screen.getByRole("tab", { name: "Harvest" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs?scope=finished", expect.anything());
  const table = await screen.findByRole("table", { name: "Finished runs" });
  expect(screen.getByRole("tab", { name: "Harvest 2", selected: true })).toBeVisible();
  expect(within(table).getByText("Harvested")).toHaveAttribute("data-tone", "ok");
  // An aborted run says so, with when it finished; its source only repeats the title.
  const aborted = within(table).getAllByRole("row")[2] as HTMLElement;
  expect(within(aborted).getByText("Aborted")).toHaveAttribute("data-tone", "bad");
  expect(within(aborted).queryByText(/specs\/older-search/)).toBeNull();
  expect(within(aborted).getByText("1 h ago")).toBeVisible();
  expect(within(table).queryByText("Source not recorded")).toBeNull();
  expect(within(table).getByRole("columnheader", { name: /Finished/ })).toBeVisible();
  expect(within(table).queryByRole("columnheader", { name: "Waiting for" })).toBeNull();
  await user.click(within(table).getByRole("button", { name: "Actions for old-export" }));
  await user.click(screen.getByRole("menuitem", { name: "Start AI Manual QA…" }));
  expect(fetch.mock.calls.some(([, init]) => init?.method === "POST")).toBe(false);
  await user.click(screen.getByRole("button", { name: "Start QA" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/old-export/qa", { method: "POST" });
  expect(await screen.findByText("AI Manual QA of old-export started as run qa-new.")).toBeVisible();
});

it("aborts an open run from its row menu only after a danger confirmation", async () => {
  const user = userEvent.setup();
  const fetch = stubRuns((_url, init) => init?.method === "POST" ? Response.json({ runId: "claim-filter", track: "pipeline", stoppedSessions: [], retainedWorktrees: [] }) : undefined);
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("button", { name: "Actions for claim-filter" }));
  expect(screen.queryByRole("menuitem", { name: "Start AI Manual QA…" })).toBeNull();
  await user.click(screen.getByRole("menuitem", { name: "Abort run…" }));
  expect(screen.getByRole("dialog", { name: "Abort this run?" })).toHaveTextContent("Abort claim-filter?");
  await user.click(screen.getByRole("button", { name: "Abort run" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/claim-filter/abort", { method: "POST" });
  expect(await screen.findByText("Aborted claim-filter.")).toBeVisible();
});

it("says what each empty tab will hold", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [] })));
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("heading", { name: "No runs in progress" })).toBeVisible();
  await user.click(screen.getByRole("tab", { name: "Needs you 0" }));
  expect(screen.getByRole("heading", { name: "Nothing needs you" })).toBeVisible();
  await user.click(screen.getByRole("tab", { name: "Harvest" }));
  expect(await screen.findByRole("heading", { name: "No finished runs" })).toBeVisible();
});

it("sequences polls and keeps the last runs visible, marked stale, after a failed refresh", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: false });
  let finishFirst!: (response: Response) => void;
  const first = new Promise<Response>(resolve => { finishFirst = resolve; });
  const request = vi.fn()
    .mockImplementationOnce(() => first)
    .mockResolvedValueOnce(Response.json({ message: "gc is unreachable" }, { status: 503 }))
    .mockResolvedValueOnce(Response.json({ runs: [run("new-run")] }));
  vi.stubGlobal("fetch", request);
  renderWithToasts(<Harness />);
  // The shared data layer reads after the first render's microtasks.
  await act(async () => { await Promise.resolve(); });
  expect(request).toHaveBeenCalledTimes(1);
  expect(screen.getByText("Reading the runs from Gas City")).toBeVisible();

  await act(async () => { vi.advanceTimersByTime(30_000); });
  expect(request).toHaveBeenCalledTimes(1);
  await act(async () => { finishFirst(Response.json({ runs: [run("old-run")] })); await first; });
  expect(screen.getByRole("link", { name: "old-run" })).toBeVisible();
  expect(screen.getByText(/^Live · updated/)).toBeVisible();

  await act(async () => { vi.advanceTimersByTime(15_000); });
  expect(request).toHaveBeenCalledTimes(2);
  expect(screen.getByRole("alert")).toHaveTextContent("Showing runs as last read. gc is unreachable");
  expect(screen.getByText(/^Stale since/)).toBeVisible();
  expect(screen.getByRole("link", { name: "old-run" })).toBeVisible();

  await act(async () => { vi.advanceTimersByTime(15_000); });
  expect(request).toHaveBeenCalledTimes(3);
  expect(screen.getByRole("link", { name: "new-run" })).toBeVisible();
  expect(screen.queryByRole("alert")).toBeNull();
  expect(screen.queryByRole("link", { name: "old-run" })).toBeNull();
});

it("moves finished Code Review and QA runs from Active to Harvest", async () => {
  const user = userEvent.setup();
  const done = [
    run("review-seven", { kind: "review", title: "Review example/widgets #7", status: "in_progress", source: "example/widgets #7",
      nextAction: { ...step("Code Review Pass", 5), state: "completed" } }),
    run("qa-done", { kind: "qa", title: "Manual QA: export", status: "in_progress", source: "Feature export", nextAction: { ...step("Manual QA Done", 8), state: "completed" } }),
  ];
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json({ runs: url.includes("scope=finished") ? finished : [...openRuns, ...done] })));
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: "Active 5" }));
  const active = screen.getByRole("table", { name: "Active runs" });
  expect(within(active).queryByText("example/widgets #7")).toBeNull();
  expect(within(active).queryByText("Nobody: finished")).toBeNull();
  await user.click(screen.getByRole("tab", { name: "Harvest" }));
  const harvest = await screen.findByRole("table", { name: "Finished runs" });
  expect(screen.getByRole("tab", { name: "Harvest 4", selected: true })).toBeVisible();
  const names = within(harvest).getAllByRole("row").slice(1).map(row => within(row).getAllByRole("link")[0]?.textContent);
  expect(names).toEqual(["example/widgets #7", "QA of export", "old-export", "older-search"]);
  await user.selectOptions(screen.getByRole("combobox", { name: "Type" }), "review");
  expect(within(screen.getByRole("table", { name: "Finished runs" })).getAllByRole("row")).toHaveLength(2);
});

it("names Solo for a direct run and a failed step for a run whose workflow step failed", async () => {
  const user = userEvent.setup();
  const failure = { step: "integrate", attempts: 3, maxAttempts: 3, error: "" };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [
    run("direct-one", { flow: "direct", nextAction: step("Implementing", 1) }),
    run("full-one", { flow: "full", nextAction: step("Implementing", 2), progress: { closed: 1, total: 2 } }),
    run("failed-one", { flow: "full", nextAction: { ...step("Integrate failed", 3), state: "blocked", failure } }),
    // Dispatch records a direct run as implementing while Solo still decides on clarifying questions.
    run("direct-asking", { flow: "direct", nextAction: step("Implementing", 1), stages: [
      { id: "questions", label: "Questions", state: "current" }, { id: "implement", label: "Implement", state: "pending" },
    ] }),
  ] })));
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: "Active 4" }));
  const rows = within(screen.getByRole("table", { name: "Active runs" })).getAllByRole("row").slice(1) as HTMLElement[];
  const byName = (name: string) => rows.find(row => within(row).queryByRole("link", { name })) as HTMLElement;
  expect(within(byName("direct-one")).getByText("Solo")).toBeVisible();
  expect(within(byName("full-one")).getByText("Hands")).toBeVisible();
  expect(within(byName("failed-one")).getByText("Step failed")).toHaveAttribute("data-tone", "bad");
  expect(within(byName("failed-one")).getByText("You: fix the failed step")).toBeVisible();
  expect(within(byName("failed-one")).queryByText("Implementing")).toBeNull();
  expect(within(byName("direct-asking")).getByText("Clarifying")).toHaveAttribute("data-tone", "wait");
  expect(within(byName("direct-asking")).getByText("Solo: clarifying questions")).toBeVisible();
  expect(within(byName("direct-asking")).queryByText("Implementing")).toBeNull();
});

it("counts a run whose gate waits for the operator under Needs you, as its detail does", async () => {
  const pendingGate = { id: "it-1", step: "test", unit: "search-index", attempt: 1, status: "closed", controlId: "it-1" };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [
    run("claim-filter", { nextAction: step("Awaiting answers", 2) }),
    run("search", { flow: "full", progress: { closed: 0, total: 1 }, nextAction: { ...step("Gate decision", 3), state: "waiting",
      waitingFor: "Operator decision on the test gate for unit search-index, which stopped at attempt 1", advanceBy: "Operator: retry or skip the gate", pendingGate } }),
    run("receipt-retry", { nextAction: step("Implementing", 1), progress: { closed: 3, total: 5 }, stages: [
    { id: "design", label: "Design", state: "done" }, { id: "implement", label: "Implement", state: "current", detail: "3/5 units" },
    { id: "draft", label: "Draft", state: "pending" },
  ] }),
  ] })));
  renderWithToasts(<Harness />);
  const table = await screen.findByRole("table", { name: "Runs that need you" });
  expect(screen.getByRole("tab", { name: "Needs you 2", selected: true })).toBeVisible();
  const row = within(table).getAllByRole("row").slice(1).find(r => within(r).queryByRole("link", { name: "search" })) as HTMLElement;
  expect(within(row).getByText("Gate decision")).toHaveAttribute("data-tone", "bad");
  expect(within(row).getByText("You: gate decision")).toBeVisible();
  expect(within(row).getByRole("link", { name: "Resolve gate" })).toHaveAttribute("href", "#/runs/search/verification");
  expect(within(row).queryByText("Implementing")).toBeNull();
});

it("says who advances a run from its recorded next action, as the run detail does, not from its phase", async () => {
  const user = userEvent.setup();
  const stages = [{ id: "design", label: "Design", state: "current" }, { id: "draft", label: "Draft", state: "pending" }];
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [
    run("unheld", { flow: "full", stages, nextAction: { ...step("Planning", 1), waitingFor: "Gas City to start the next step; no agent session holds one", advanceBy: "Gas City" } }),
    run("untaken", { flow: "direct", nextAction: { ...step("Implement", 2), waitingFor: "An agent session to take the step; none holds it yet",
      advanceBy: "Gas City routes it to app/bulletfarm.solo" } }),
    run("held", { flow: "full", phase: "planning", nextAction: { ...step("Plan", 3), holder: "app/bulletfarm.architect-1",
      waitingFor: "Architect is writing the design", advanceBy: "Architect, session app/bulletfarm.architect-1; Gas City confirms the transition" } }),
  ] })));
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: "Active 3" }));
  const rows = within(screen.getByRole("table", { name: "Active runs" })).getAllByRole("row").slice(1) as HTMLElement[];
  const byName = (name: string) => rows.find(row => within(row).queryByRole("link", { name })) as HTMLElement;
  expect(within(byName("unheld")).getByText("Gas City")).toBeVisible();
  expect(within(byName("unheld")).queryByText("Architect")).toBeNull();
  expect(within(byName("untaken")).getByText("Gas City routes it to app/bulletfarm.solo")).toBeVisible();
  expect(within(byName("held")).getByText("Architect is writing the design")).toBeVisible();
});

it("shows a run's source only when it adds something to the title", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [
    run("checkout"), run("saved-carts", { source: "https://issues.example.com/browse/SHOP-218" }),
  ] })));
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: "Active 2" }));
  const table = screen.getByRole("table", { name: "Active runs" });
  expect(within(table).queryByText(/specs\/checkout/)).toBeNull();
  expect(within(table).getByText(/issues\.example\.com\/browse\/SHOP-218/)).toBeVisible();
});

it("puts runs a stopped city or suspended rig holds up under Needs you and says how to resume", async () => {
  const halted = { haltedBy: "rig_suspended", message: "Rig app is suspended: no agent starts on its work and its automations' runs do not advance.",
    resume: "gc --city /home/dev/cities/demo rig resume app" };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [
    run("stuck", { flow: "full", nextAction: { ...step("Implement", 1), state: "waiting", halted,
      waitingFor: "Rig app is suspended", advanceBy: "Operator: run gc --city /home/dev/cities/demo rig resume app" } }),
  ] })));
  renderWithToasts(<Harness />);
  const table = await screen.findByRole("table", { name: "Runs that need you" });
  const row = within(table).getAllByRole("row")[1] as HTMLElement;
  expect(within(row).getByText("Rig suspended")).toHaveAttribute("data-tone", "bad");
  expect(within(row).getByText("You: resume the rig")).toBeVisible();
  expect(screen.getByText(/Rig app is suspended: no agent starts/)).toBeVisible();
  expect(screen.getByText(/rig resume app/)).toBeInTheDocument();
});

it("lists an aborted run as Aborted in Harvest, with no Inspect", async () => {
  const user = userEvent.setup();
  const aborted = run("dark-mode", { status: "closed", nextAction: { ...step("Run aborted", 5), state: "blocked",
    waitingFor: "Nothing; abort was recorded", advanceBy: "Operator can inspect retained work or start another run" } });
  vi.stubGlobal("fetch", vi.fn(async (input: RequestInfo | URL) =>
    Response.json({ runs: String(input).includes("scope=finished") ? [aborted] : [] })));
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("tab", { name: /Harvest/ }));
  const harvest = await screen.findByRole("table", { name: "Finished runs" });
  const row = within(harvest).getAllByRole("row")[1] as HTMLElement;
  expect(within(row).getByText("Aborted")).toBeVisible();
  expect(within(row).queryByRole("link", { name: "Inspect" })).toBeNull();
});

it("says at once that the runs are being read, and keeps the last ones with their age when it opens again", async () => {
  let answer: (response: Response) => void = () => undefined;
  vi.stubGlobal("fetch", vi.fn(() => new Promise<Response>(resolve => { answer = resolve; })));
  const first = renderWithToasts(<Harness />);
  expect(screen.getByText("Refreshing")).toBeVisible();
  expect(screen.getByText("Reading the runs from Gas City")).toBeVisible();
  expect(screen.queryByText("No runs in progress")).toBeNull();
  await act(async () => { await Promise.resolve(); });
  await act(async () => { answer(Response.json({ runs: openRuns })); });
  expect(await screen.findByRole("table", { name: "Runs that need you" })).toBeVisible();
  expect(screen.getByText(/^Live · updated/)).toBeVisible();
  first.unmount();

  renderWithToasts(<Harness />);
  expect(screen.getByRole("table", { name: "Runs that need you" })).toBeVisible();
  expect(screen.getByText(/^Refreshing · updated/)).toBeVisible();
});
