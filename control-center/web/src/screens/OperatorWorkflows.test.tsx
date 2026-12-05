import { render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "../App";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

const routes = [
  ["/runs", "Runs"],
  ["/runs/demo-1", "Feature progress"],
  ["/runs/demo-1/design", "demo-1"],
  ["/agents", "Agents"],
  ["/automatizations", "Automations"],
  ["/guzzoline", "Guzzoline"],
  ["/health", "Health"],
  ["/settings", "Settings"],
] as const;

it.each(routes)("keeps %s explicit and degraded when every data call fails", async (route, heading) => {
  const consoleError = vi.spyOn(console, "error").mockImplementation(() => undefined);
  const request = vi.fn(async () => Response.json({ message: "Synthetic service unavailable" }, { status: 503 }));
  vi.stubGlobal("fetch", request);
  window.location.hash = route;
  render(<App />);

  expect(await screen.findByRole("heading", { name: heading })).toBeVisible();
  await waitFor(() => expect(screen.getAllByRole("alert").length).toBeGreaterThan(0));
  expect(screen.getByRole("main")).not.toHaveTextContent("Page not found");
  expect(screen.queryByRole("heading", { name: "No active runs" })).not.toBeInTheDocument();
  expect(request.mock.calls.length).toBeGreaterThan(0);
  expect(consoleError).not.toHaveBeenCalled();
});
