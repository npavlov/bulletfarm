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
      : url === "/api/v1/runs/demo-1" ? { run, units: [] }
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
  await user.click(await screen.findByRole("link", { name: "Configure code review" }));
  expect(await screen.findByRole("tab", { name: "Review history" })).toBeVisible();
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
