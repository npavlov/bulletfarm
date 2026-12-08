import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RunEnvironment } from "./RunEnvironment";

afterEach(() => vi.unstubAllGlobals());

it("starts the local build, and stops it only after confirming its isolated data is removed", async () => {
  let running = false;
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method === "PUT") running = true;
    if (init?.method === "DELETE") running = false;
    return Response.json({ runId: "bf-one", state: running ? "running" : "stopped", log: running ? "Ready for requests" : "", message: "", url: running ? "http://127.0.0.1:4001/" : "" });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunEnvironment run="bf-one" title="Export records" />);
  expect(await screen.findByText("Stopped")).toHaveAttribute("data-tone", "idle");
  await user.click(screen.getByRole("button", { name: "Start local build" }));
  expect(await screen.findByRole("link", { name: /Open local build/ })).toHaveAttribute("href", "http://127.0.0.1:4001/");
  expect(screen.getByText("Running")).toHaveAttribute("data-tone", "ok");
  expect(await screen.findByText("Ready for requests")).toBeVisible();
  expect(screen.getByText("Local build of Export records is starting.")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Stop local build…" }));
  expect(fetch.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(false);
  expect(screen.getByRole("dialog", { name: "Stop local build?" })).toHaveTextContent(/isolated data is removed/);
  await user.click(screen.getByRole("button", { name: "Stop local build" }));
  expect(await screen.findByRole("button", { name: "Start local build" })).toBeVisible();
  expect(fetch.mock.calls.every(([url]) => url === "/api/v1/runs/bf-one/environment")).toBe(true);
});

it("names why a local build cannot start, with the command output behind Technical details", async () => {
  vi.stubGlobal("fetch", vi.fn(async (_url: string, init?: RequestInit) => init?.method === "PUT"
    ? Response.json({ error: "preview_unavailable", message: "Could not start the local build: the confirmed profile has no preview configuration.",
      detail: "gc bulletfarm env start: exit status 1\nbulletfarm: env: the confirmed profile has no preview configuration" }, { status: 409 })
    : Response.json({ runId: "bf-one", state: "stopped", log: "", message: "", url: "" })));
  const user = userEvent.setup();
  renderWithToasts(<RunEnvironment run="bf-one" title="Export records" />);
  await user.click(await screen.findByRole("button", { name: "Start local build" }));
  expect(await screen.findByText("Could not start the local build: the confirmed profile has no preview configuration.")).toBeVisible();
  expect(screen.queryByText(/Gas City did not complete/)).toBeNull();
  await user.click(screen.getByText("Technical details"));
  expect(screen.getByText(/exit status 1/)).toBeVisible();
});
