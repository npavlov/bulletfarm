import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "./App";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

it("lands on live features and keeps the selected feature when switching views", async () => {
  const run = { id: "demo-1", title: "Export records", status: "open", progress: { closed: 0, total: 1 } };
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
  expect(screen.getByRole("heading", { name: "Features" })).toBeVisible();
  await user.click(await screen.findByRole("link", { name: "Export records" }));
  expect(await screen.findByRole("heading", { name: "Feature progress" })).toBeVisible();
  expect(screen.queryByRole("heading", { name: "Dispatch a feature" })).toBeNull();
  await user.click(screen.getByRole("tab", { name: "Local build" }));
  expect(await screen.findByRole("heading", { name: "Local build" })).toBeVisible();
  expect(window.location.hash).toBe("#/features/demo-1/environment");
  expect(screen.queryByRole("heading", { name: "Feature progress" })).toBeNull();
  await user.click(within(nav).getByRole("tab", { name: "Automatizations" }));
  expect(await screen.findByRole("button", { name: "New Automations" })).toBeVisible();
  expect(nav).toBeInTheDocument();
});

it("opens the terminal only for the feature in a bookmarked route", async () => {
  const runs = [
    { id: "demo-first", title: "First", progress: { closed: 0, total: 1 } },
    { id: "demo-selected", title: "Selected", progress: { closed: 0, total: 1 } },
  ];
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (init?.method === "POST") return new Response(null, { status: 204 });
    return Response.json(url === "/api/v1/runs" ? { runs } : url.includes("orders") ? { orders: [] } : []);
  });
  vi.stubGlobal("fetch", request);
  window.location.hash = "/runs/demo-selected/terminal";
  render(<App />);
  const launch = await screen.findByRole("button", { name: "Open host terminal" });
  expect(request.mock.calls.some(([, init]) => init?.method === "POST")).toBe(false);
  await userEvent.click(launch);
  expect(request).toHaveBeenCalledWith("/api/v1/runs/demo-selected/terminal", { method: "POST" });
  expect(await screen.findByText(/opened the terminal in the selected feature worktree/i)).toBeVisible();
});

it("sends legacy global terminal bookmarks to the feature list", async () => {
  window.location.hash = "/terminal";
  vi.stubGlobal("fetch", vi.fn(async (url: string) =>
    Response.json(url.includes("/runs") ? { runs: [] } : url.includes("orders") ? { orders: [] } : [])));
  render(<App />);
  expect(await screen.findByRole("heading", { name: "No active features" })).toBeVisible();
  expect(screen.queryByRole("button", { name: /terminal/i })).toBeNull();
});

it("creates a persisted disabled code review through the type picker with one list read on return", async () => {
  const user = userEvent.setup();
  let orders: Record<string, unknown>[] = [];
  const request = vi.fn(async (url: string, options: RequestInit = {}) => {
    if (url === "/api/v1/review-orders/review-example" && options.method === "POST") {
      orders = [{ ...JSON.parse(String(options.body)), name: "review-example", enabled: false }];
      return new Response(null, { status: 204 });
    }
    if (url === "/api/v1/review-orders") return Response.json({ orders });
    return Response.json([]);
  });
  vi.stubGlobal("fetch", request);
  window.location.hash = "/automatizations";
  render(<App />);
  expect(await screen.findByText("No automations yet")).toBeVisible();
  expect(screen.getByRole("main")).not.toHaveTextContent(/code review/i);
  const reads = () => request.mock.calls.filter(([url]) => url === "/api/v1/review-orders").length;
  expect(reads()).toBe(1);
  await user.click(screen.getByRole("button", { name: "New Automations" }));
  expect(await screen.findByRole("button", { name: "AI Manual QA (planned)" })).toBeDisabled();
  await user.click(screen.getByRole("button", { name: "Code review" }));
  await user.click(await screen.findByRole("button", { name: "Continue" }));
  expect(screen.getByText("Enter the repository path.")).toBeVisible();
  await user.type(screen.getByLabelText(/Order name/), "review-example");
  await user.type(screen.getByRole("textbox", { name: /^Repository/ }), "example/widgets");
  await user.click(screen.getByRole("radio", { name: "GitLab" }));
  await user.click(screen.getByRole("button", { name: "Continue" }));
  await user.type(screen.getByLabelText("Changed path globs"), "ui/**{Enter}");
  await user.click(screen.getByRole("button", { name: "Continue" }));
  expect(screen.getByText("gitlab.com/example/widgets")).toBeVisible();
  expect(screen.getByText("ui/**")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Back" }));
  expect(screen.getByText("ui/**")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Continue" }));
  expect(reads()).toBe(1);
  await user.click(screen.getByRole("button", { name: "Create automation" }));
  expect(await screen.findByRole("switch", {name:/example\/widgets/})).not.toBeChecked();
  expect(window.location.hash).toBe("#/automatizations");
  expect(screen.getByText("review-example")).toBeVisible();
  expect(orders[0]).toMatchObject({ forge: "gitlab", repository: "example/widgets", filters: { paths: ["ui/**"] } });
  expect(reads()).toBe(2);
  expect(request.mock.calls.some(([url]) => url === "/api/v1/orders")).toBe(false);
});

it("supports direct wizard bookmarks without requesting configured or scheduled orders", async () => {
  const request = vi.fn(async () => Response.json([]));
  vi.stubGlobal("fetch", request);
  window.location.hash = "/automatizations/new/code-review";
  render(<App />);
  expect(await screen.findByRole("heading", { name: "New code review" })).toBeVisible();
  expect(request).not.toHaveBeenCalled();
});

it("keeps legacy Witness history bookmarks and opens the native scheduled orders on request", async () => {
  const request = vi.fn(async (url: string) => Response.json(url.startsWith("/api/v1/review-history") ? { reviews: [], hasMore: false }
    : url.includes("orders") ? { orders: [] } : []));
  vi.stubGlobal("fetch", request);
  window.location.hash = "/witness/history";
  render(<App />);
  expect(await screen.findByRole("tab", {name:"Review history"})).toHaveAttribute("aria-selected","true");
  await userEvent.click(screen.getByRole("link",{name:"All automatizations"}));
  await userEvent.click(await screen.findByRole("link",{name:"Scheduled orders"}));
  expect(await screen.findByRole("heading",{name:"Scheduled orders"})).toBeVisible();
  expect(request.mock.calls.some(([url])=>url==="/api/v1/orders")).toBe(true);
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
