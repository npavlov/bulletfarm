import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "./App";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

it("lands on live runs and keeps the selected run when switching views", async () => {
  const run = { id: "demo-1", title: "Export records", status: "open", progress: { closed: 0, total: 1 } };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    const body = url === "/api/v1/runs" ? { runs: [run] }
      : url === "/api/v1/runs/demo-1" ? { run, units: [] }
      : url === "/api/v1/review-orders" ? { orders: [] }
      : url.startsWith("/api/v1/budgets") ? [] : { state: "stopped" };
    return { ok: true, json: async () => body };
  }));
  const user = userEvent.setup();
  render(<App />);
  const nav = screen.getByRole("navigation", { name: "Sections" });
  expect(screen.getByRole("heading", { name: "Runs" })).toBeVisible();
  await user.click(await screen.findByRole("link", { name: "Export records" }));
  expect(await screen.findByRole("heading", { name: "Run progress" })).toBeVisible();
  expect(screen.queryByRole("heading", { name: "Dispatch a feature" })).toBeNull();
  await user.click(screen.getByRole("tab", { name: "Local build" }));
  expect(await screen.findByRole("heading", { name: "Local build" })).toBeVisible();
  expect(window.location.hash).toBe("#/runs/demo-1/environment");
  expect(screen.queryByRole("heading", { name: "Run progress" })).toBeNull();
  await user.click(within(nav).getByRole("tab", { name: "Witness" }));
  expect(await screen.findByRole("tab", { name: "Review history" })).toBeVisible();
  expect(nav).toBeInTheDocument();
});
