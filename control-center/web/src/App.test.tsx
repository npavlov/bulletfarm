import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "./App";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

it("lands on live features and keeps the selected feature when switching views", async () => {
  const run = { id: "demo-1", kind: "feature", title: "Export records", status: "open", progress: { closed: 0, total: 1 } };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    const body = url.startsWith("/api/v1/runs?") || url === "/api/v1/runs" ? { runs: [run] }
      : url === "/api/v1/runs/demo-1?progressOnly=true" ? { run, units: [] }
      : url.endsWith("orders") ? { orders: [] }
      : url.startsWith("/api/v1/budgets") ? [] : { state: "stopped" };
    return { ok: true, json: async () => body };
  }));
  const user = userEvent.setup();
  render(<App />);
  const nav = screen.getByRole("navigation", { name: "Sections" });
  expect(screen.getByRole("heading", { name: "Runs" })).toBeVisible();
  expect(document.title).toBe("Runs · Bullet Farm");
  await user.click(await screen.findByRole("link", { name: "Export records" }));
  expect(await screen.findByRole("heading", { level: 1, name: "Export records" })).toBeVisible();
  expect(await screen.findByRole("heading", { name: "Units" })).toBeVisible();
  expect(document.title).toBe("Run details · Bullet Farm");
  expect(screen.getByRole("main")).toHaveFocus();
  expect(screen.getByRole("tabpanel")).toHaveAttribute("aria-labelledby", "run-demo-1-progress-panel-tab");
  expect(screen.queryByRole("heading", { name: "Dispatch a feature" })).toBeNull();
  await user.click(await screen.findByRole("tab", { name: "Local build" }));
  expect(await screen.findByRole("heading", { name: "Local build" })).toBeVisible();
  expect(window.location.hash).toBe("#/runs/demo-1/environment");
  expect(screen.queryByRole("heading", { name: "Units" })).toBeNull();
  await user.click(within(nav).getByRole("link", { name: "Automations" }));
  expect((await screen.findAllByRole("button", { name: "New automation" }))[0]).toBeVisible();
  expect(window.location.hash).toBe("#/automations/rules");
  expect(nav).toBeInTheDocument();
  expect(within(nav).getByRole("link", { name: "Automations" })).toHaveAttribute("aria-current", "page");
  expect(screen.getByRole("tab", { name: "Rules", selected: true })).toBeVisible();
  expect(document.title).toBe("Rules · Automations · Bullet Farm");
  expect(screen.getByRole("main")).toHaveFocus();
});

it("keeps focus on a route tab list while arrow keys move through its views", async () => {
  const run = { id: "demo-1", kind: "feature", title: "Export records", status: "open", progress: { closed: 0, total: 1 } };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json(
    url.startsWith("/api/v1/runs/demo-1") ? { run, units: [] }
      : url.startsWith("/api/v1/runs") ? { runs: [run] }
        : url.includes("orders") ? { orders: [] } : [])));
  window.location.hash = "/runs/demo-1";
  const user = userEvent.setup();
  render(<App />);
  await screen.findByRole("tab", { name: "Local build" });
  const [first, second, third] = screen.getAllByRole("tab");
  if (!first || !second || !third) throw new Error("expected three run views");
  first.focus();
  await user.keyboard("{ArrowRight}");
  await vi.waitFor(() => expect(screen.getByRole("tab", { selected: true })).toBe(second));
  expect(second).toHaveFocus();
  await user.keyboard("{ArrowRight}");
  await vi.waitFor(() => expect(screen.getByRole("tab", { selected: true })).toBe(third));
  expect(third).toHaveFocus();
  expect(screen.getByRole("main")).not.toHaveFocus();
});

it("opens the terminal only for the feature in a bookmarked route", async () => {
  const runs = [
    { id: "demo-first", kind: "feature", title: "First", progress: { closed: 0, total: 1 } },
    { id: "demo-selected", kind: "feature", title: "Selected", progress: { closed: 0, total: 1 } },
  ];
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (init?.method === "POST") return new Response(null, { status: 204 });
    if (url === "/api/v1/runs/demo-selected?progressOnly=true") return Response.json({ run: runs[1], units: [] });
    return Response.json(url === "/api/v1/runs" ? { runs } : url.includes("orders") ? { orders: [] } : []);
  });
  vi.stubGlobal("fetch", request);
  window.location.hash = "/runs/demo-selected/terminal";
  render(<App />);
  const launch = await screen.findByRole("button", { name: "Open in host terminal" });
  const posts = () => request.mock.calls.filter(([, init]) => init?.method === "POST").map(([url]) => url);
  expect(posts()).toEqual(["/api/v1/runs/demo-selected/terminal/session"]);
  await userEvent.click(launch);
  expect(posts()).toContain("/api/v1/runs/demo-selected/terminal");
  expect(await screen.findByText(/opened the session in a terminal window on the host/i)).toBeVisible();
});

it("sends legacy global terminal bookmarks to the feature list", async () => {
  window.location.hash = "/terminal";
  vi.stubGlobal("fetch", vi.fn(async (url: string) =>
    Response.json(url.includes("/runs") ? { runs: [] } : url.includes("orders") ? { orders: [] } : [])));
  render(<App />);
  expect(await screen.findByRole("heading", { name: "No runs in progress" })).toBeVisible();
  expect(screen.queryByRole("button", { name: /terminal/i })).toBeNull();
});

it("reads only automatic pauses away from the configured orders list", async () => {
  const request = vi.fn(async (url: string) => {
    if (url === "/api/v1/review-orders?pausedOnly=true") return Response.json({ orders: [
      { name: "review-paused", host:"github.com", repository:"example/widgets", enabled:false, pauseReason:"Three failed checks" },
    ] });
    return Response.json(url.includes("/runs") ? {runs:[]} : []);
  });
  vi.stubGlobal("fetch", request);
  window.location.hash = "/features";
  render(<App />);
  expect(await screen.findByText(/Three failed checks/)).toBeVisible();
  expect(request.mock.calls.filter(([url]) => url.startsWith("/api/v1/review-orders")).map(([url]) => url))
    .toEqual(["/api/v1/review-orders?pausedOnly=true"]);
});

it("lists every run type with its source and preserves legacy runs", async () => {
  const runs = [
    { id: "feature-one", kind: "feature", title: "Export records", source: "specs/export", status: "open", progress: { closed: 1, total: 2 } },
    { id: "qa-one", kind: "qa", title: "Exercise export", source: "Feature feature-one", status: "in_progress", progress: { closed: 0, total: 1 } },
    { id: "review-one", kind: "review", title: "Review widgets", source: "example/widgets #7", status: "open", progress: { closed: 0, total: 3 } },
    { id: "old-one", kind: "legacy", title: "Older run", status: "open", progress: { closed: 0, total: 0 } },
  ];
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json(
    url === "/api/v1/runs" ? { runs } : url.includes("orders") ? { orders: [] } : [],
  )));
  render(<App />);
  const table = await screen.findByRole("table", { name: "Active runs" });
  expect(within(table).getByText(/AI Manual QA · .*Feature feature-one/)).toBeVisible();
  expect(within(table).getByText(/specs\/export/)).toBeVisible();
  expect(within(table).getByText(/Code Review · .*example\/widgets #7/)).toBeVisible();
  expect(within(table).getByText(/Legacy run · .*Source not recorded/)).toBeVisible();
  for (const [title, id] of [["Export records", "feature-one"], ["Exercise export", "qa-one"], ["Review widgets", "review-one"], ["Older run", "old-one"]]) {
    expect(within(table).getByRole("link", { name: title })).toHaveAttribute("href", `#/runs/${id}`);
  }
  expect(within(table).getByText("Testing")).toHaveAttribute("data-tone", "wait");
  expect(within(table).getByText("Reviewing")).toHaveAttribute("data-tone", "wait");
  expect(within(table).getAllByRole("link", { name: "Open" })).toHaveLength(4);
  expect(screen.getByRole("tab", { name: "Active 4", selected: true })).toBeVisible();
});


it("routes the former Maintenance bookmark to the one Health workspace", async () => {
  vi.stubGlobal("fetch", vi.fn((url: string) => {
    if (url === "/api/v1/health") return new Promise<Response>(() => {});
    if (url.endsWith("/stale-worktrees")) return Promise.resolve(Response.json({ worktrees: [] }));
    return Promise.resolve(Response.json(url.includes("orders") ? { orders: [] } : []));
  }));
  window.location.hash = "/settings/maintenance";
  render(<App />);
  expect(await screen.findByRole("heading", { name: "Health" })).toBeVisible();
  const nav = screen.getByRole("navigation", { name: "Sections" });
  expect(within(nav).getByRole("link", { name: "Health" })).toHaveAttribute("aria-current", "page");
  expect(screen.getByRole("tab", { name: "Maintenance", selected: true })).toBeVisible();
  expect(window.location.hash).toBe("#/health/maintenance");
  expect(document.title).toBe("Maintenance · Health · Bullet Farm");
});


it("opens selected QA detail with its next action, plan, and evidence", async () => {
  const run = { id: "qa-one", kind: "qa", title: "Exercise export", source: "Feature feature-one", status: "closed", progress: { closed: 1, total: 1 } };
  const detail = {
    run, units: [{ id: "qa-work", runId: "qa-one", title: "Exercise export", status: "closed", type: "manual-qa" }],
    nextAction: { state: "completed", currentStep: "Manual QA Done", waitingFor: "Nothing; the QA report is recorded", advanceBy: "Operator can inspect results", lastTransition: "Recorded state: done", lastTransitionAt: "2026-01-02T03:04:05Z" },
    qa: { sourceRunId: "feature-one", qaRunId: "qa-one", headSha: "0123456789012345678901234567890123456789", state: "done", summary: "One criterion passed.",
      plan: [{ id: "saved-value", criterion: "Shows the saved value.", driver: "http", action: "GET /item", expected: "The saved value is returned." }],
      criteria: [{ scenario_id: "saved-value", criterion: "Shows the saved value.", result: "pass", action: "GET /item", evidence: "Response contained the saved value.", interaction_ids: ["0123456789abcdef01234567"] }] },
  };
  const request = vi.fn(async (url: string) => Response.json(
    url === "/api/v1/runs/qa-one?progressOnly=true" ? detail : url.includes("orders") ? { orders: [] } : [],
  ));
  vi.stubGlobal("fetch", request);
  window.location.hash = "/runs/qa-one";
  render(<App />);
  expect(await screen.findByRole("heading", { level: 1, name: "Exercise export" })).toBeVisible();
  expect(screen.getAllByText("Finished")[0]).toHaveAttribute("data-tone", "ok");
  expect(screen.getByText("Finished. The QA report is recorded.")).toBeVisible();
  expect(screen.getByRole("region", { name: "Details" })).toHaveTextContent("feature-one");
  expect(screen.queryByRole("tab", { name: /Design/ })).toBeNull();
  expect(screen.queryByRole("tab", { name: "Local build" })).toBeNull();
  await userEvent.click(screen.getByRole("tab", { name: "Results" }));
  expect(await screen.findByText("Response contained the saved value.")).toBeVisible();
  expect(screen.getAllByText("GET /item")).toHaveLength(2);
  expect(screen.getByText("The saved value is returned.")).toBeVisible();
  expect(window.location.hash).toBe("#/runs/qa-one/results");
  expect(request.mock.calls.filter(([url]) => String(url).startsWith("/api/v1/runs/"))).toHaveLength(1);
  expect(screen.getByRole("tab", { name: "Agents" })).toBeVisible();
});

it("opens Code Review detail with its target and publication-verified findings", async () => {
  const run = { id: "review-one", kind: "review", title: "Review widgets", source: "example/widgets #7", sourceUrl: "https://github.com/example/widgets/pull/7", status: "closed", progress: { closed: 3, total: 3 } };
  const detail = {
    run, units: [], nextAction: { state: "completed", currentStep: "Code Review Pass", waitingFor: "Nothing", advanceBy: "Operator" },
    review: { orderName: "review-widgets", forge: "github", repository: "example/widgets", changeNumber: 7, changeUrl: run.sourceUrl,
      headSha: "abcdefabcdefabcdefabcdefabcdefabcdefabcd", verdict: "changes_requested", posted: false, lanes: ["correctness"],
      findings: [{ path: "service.ts", line: 12, side: "new", claim: "Retry limit is ignored.", severity: "high", confidence: "high", evidence: "The retry branch returns unconditionally.", suggestedFix: "Check the counter before retrying." }] },
  };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json(
    url === "/api/v1/runs/review-one?progressOnly=true" ? detail : url.includes("orders") ? { orders: [] } : [],
  )));
  window.location.hash = "/runs/review-one";
  render(<App />);
  expect(await screen.findByRole("heading", { level: 1, name: "Review widgets" })).toBeVisible();
  const details = screen.getByRole("region", { name: "Details" });
  expect(within(details).getByRole("link", { name: /example\/widgets #7/ })).toHaveAttribute("href", run.sourceUrl);
  expect(details).toHaveTextContent("Report only");
  expect(details).toHaveTextContent("Changes requested");
  expect(screen.getByRole("link", { name: /Open change/ })).toHaveAttribute("href", run.sourceUrl);
  expect(screen.queryByRole("tab", { name: /Design/ })).toBeNull();
  expect(screen.getByRole("tab", { name: "Agents" })).toBeVisible();
  await userEvent.click(screen.getByRole("tab", { name: "Findings 1" }));
  expect(screen.getByText("Retry limit is ignored.", { selector: "td" })).toBeVisible();
  expect(screen.getByText("Evidence: The retry branch returns unconditionally.")).toBeVisible();
});

it("counts the runs that need the operator on the Runs navigation item, and leaves zero out", async () => {
  const step = (currentStep: string) => ({ state: "active", currentStep, waitingFor: "", advanceBy: "", lastTransitionAt: "2026-12-08T10:00:00Z" });
  let runs = [
    { id: "needs-answers", kind: "feature", title: "Needs answers", status: "open", progress: { closed: 0, total: 0 }, nextAction: step("Awaiting answers") },
    { id: "needs-approval", kind: "feature", title: "Needs approval", status: "open", progress: { closed: 0, total: 0 }, nextAction: step("Awaiting approval") },
    { id: "working", kind: "feature", title: "Working", status: "open", progress: { closed: 1, total: 3 }, nextAction: step("Implementing") },
  ];
  const request = vi.fn(async (url: string) => Response.json(url === "/api/v1/runs" ? { runs } : url.includes("orders") ? { orders: [] } : []));
  vi.stubGlobal("fetch", request);
  window.location.hash = "/agents";
  const view = render(<App />);
  const nav = screen.getByRole("navigation", { name: "Sections" });
  expect(await within(nav).findByRole("link", { name: "Runs 2 runs need you" })).toHaveAttribute("href", "#/runs");
  expect(within(nav).getByRole("link", { name: "Automations" })).toBeVisible();
  view.unmount();
  runs = runs.slice(2);
  render(<App />);
  expect(await screen.findByRole("heading", { name: "Agents" })).toBeVisible();
  await new Promise(resolve => setTimeout(resolve, 20));
  expect(within(screen.getByRole("navigation", { name: "Sections" })).getByRole("link", { name: "Runs" })).toBeVisible();
});

it("counts quiet agents and paused or failing automations on their navigation items", async () => {
  const ago = (minutes: number) => new Date(Date.now() - minutes * 60_000).toISOString();
  const session = (id: string, lastActiveAt: string) => ({ id, name: id, role: "hands", rig: "app", state: "active", template: "hands", lastActiveAt });
  const review = { name: "review-widgets", forge: "github", repository: "acme/widgets", enabled: false, pauseReason: "3 consecutive review failures" };
  const qa = (name: string, enabled: boolean, lastOutcome: string) => ({ name, forge: "github", repository: "acme/widgets", enabled, lastOutcome });
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url === "/api/v1/agents?state=active") return Response.json({ agents: [session("quiet", ago(40)), session("busy", ago(1))] });
    if (url === "/api/v1/qa-orders") return Response.json({ orders: [qa("qa-blocked", true, "blocked"), qa("qa-off", false, "blocked"), qa("qa-ok", true, "finished")] });
    if (url.startsWith("/api/v1/review-orders")) return Response.json({ orders: [review] });
    return Response.json(url === "/api/v1/runs" ? { runs: [] } : []);
  }));
  window.location.hash = "/settings";
  render(<App />);
  const nav = screen.getByRole("navigation", { name: "Sections" });
  expect(await within(nav).findByRole("link", { name: "Agents 1 agent needs attention" })).toHaveAttribute("href", "#/agents");
  expect(await within(nav).findByRole("link", { name: "Automations 2 automations need attention" })).toBeVisible();
});

it("titles the document for the page shown, a not-found page included", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url.startsWith("/api/v1/runs/no-such-run")) return Response.json({ message: 'No run with id "no-such-run".' }, { status: 404 });
    if (url.startsWith("/api/v1/usage")) return Response.json([]);
    return Response.json(url.includes("orders") ? { orders: [] } : url === "/api/v1/runs" ? { runs: [] } : []);
  }));
  window.location.hash = "/runs/BAD_ID";
  const page = render(<App />);
  expect(await screen.findByRole("heading", { name: "Page not found" })).toBeVisible();
  expect(document.title).toBe("Page not found · Bullet Farm");
  page.unmount();

  window.location.hash = "/automations/rules/nothing";
  const rule = render(<App />);
  expect(await screen.findByRole("heading", { name: "Page not found" })).toBeVisible();
  expect(document.title).toBe("Page not found · Bullet Farm");
  rule.unmount();

  window.location.hash = "/runs/no-such-run";
  const run = render(<App />);
  expect(await screen.findByRole("heading", { level: 1, name: "Run not found" })).toBeVisible();
  expect(document.title).toBe("Run not found · Bullet Farm");
  expect(screen.queryByText(/Offline/)).toBeNull();
  run.unmount();

  // Spend for a run that does not exist and has nothing recorded: not found, not an empty spend page.
  window.location.hash = "/guzzoline/runs/no-such-run";
  render(<App />);
  expect(await screen.findByRole("heading", { level: 1, name: "Run not found" })).toBeVisible();
  expect(document.title).toBe("Run not found · Guzzoline · Bullet Farm");
  expect(screen.queryByText("Spend by unit")).toBeNull();
  expect(screen.queryByRole("link", { name: "Open run" })).toBeNull();
});

it("names the attached city and the served rig in the shell, linking the rig to Settings › Rigs", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json(
    url === "/api/v1/context" ? { cityName: "north", cityPath: "/srv/cities/north", rig: "widgets", rigSelection: "configured", changeRig: "Restart it." }
      : url.startsWith("/api/v1/runs") ? { runs: [] }
        : url.includes("orders") ? { orders: [] } : [])));
  render(<App />);
  const bar = screen.getByRole("banner");
  expect(await within(bar).findByText("north")).toBeVisible();
  expect(within(bar).getByRole("link", { name: "widgets" })).toHaveAttribute("href", "#/settings/rigs");
});
