import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { FakeSocket } from "../test/socket";
import { AgentSession, Agents } from "./Agents";

vi.mock("@xterm/xterm", async () => await import("../test/xterm"));
vi.mock("@xterm/addon-fit", () => ({ FitAddon: class { fit() {} } }));
vi.mock("@xterm/xterm/css/xterm.css", () => ({}));

const backend = {
  id: "worker/17", name: "Worker 17", template: "demo/bulletfarm.backend", role: "backend",
  state: "active", rig: "demo", provider: "claude", runId: "spec-2", unitId: "api",
  beadId: "step-4", workDir: "/tmp/example/units/api",
};
const consoleGrant = { agentId: "worker/17", session: "worker-17", token: "one-time-token", expiresAt: "2026-12-08T12:00:30Z" };
beforeEach(() => {
  FakeSocket.instances = [];
  vi.stubGlobal("WebSocket", FakeSocket);
});
afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

it("lists live sessions with run links, and switches to All and Needs attention through the address", async () => {
  const user = userEvent.setup();
  const quiet = new Date(Date.now() - 40 * 60_000).toISOString();
  const request = vi.fn(async (url: string) => Response.json({ agents: url.endsWith("?state=active")
    ? [backend]
    : [backend, { ...backend, id: "worker-8", name: "Worker 8", state: "asleep", runId: "", unitId: "" },
      { ...backend, id: "worker-9", name: "Worker 9", state: "active", lastActiveAt: quiet },
      { ...backend, id: "worker-10", name: "Worker 10", state: "quarantined", runId: "" }] }));
  vi.stubGlobal("fetch", request);
  window.location.hash = "/agents";
  const view = render(<Agents query="" />);
  expect(await screen.findByRole("link", { name: "Worker 17" })).toHaveAttribute("href", "#/agents/worker%2F17");
  expect(screen.getByRole("link", { name: "spec-2" })).toHaveAttribute("href", "#/runs/spec-2");
  expect(screen.getByText("Running")).toHaveAttribute("data-tone", "wait");
  expect(screen.queryByRole("button", { name: /^Refresh$/ })).toBeNull();
  await user.click(screen.getByRole("radio", { name: "All" }));
  expect(window.location.hash).toBe("#/agents?show=all");
  view.rerender(<Agents query="show=all" />);
  expect(await screen.findByRole("link", { name: "Worker 8" })).toBeInTheDocument();
  view.rerender(<Agents query="show=attention" />);
  expect(await screen.findByRole("link", { name: "Worker 9" })).toBeInTheDocument();
  expect(screen.getByRole("link", { name: "Worker 10" })).toBeInTheDocument();
  expect(screen.queryByRole("link", { name: "Worker 17" })).toBeNull();
  expect(screen.getByText("Quiet")).toBeVisible();
  expect(screen.getByText("Quarantined")).toHaveAttribute("data-tone", "bad");
  expect(request.mock.calls.map(([url]) => url)).toEqual(["/api/v1/agents?state=active", "/api/v1/agents?state=all"]);
});

it("opens the host terminal for the chosen session and stops only after confirmation", async () => {
  let state = "active";
  const request = vi.fn(async (path: string, options?: RequestInit) => {
    if (path.endsWith("/console")) return Response.json(consoleGrant);
    if (path.endsWith("/terminal")) return new Response(null, { status: 204 });
    if (path.endsWith("/stop") && options?.method === "POST") {
      state = "suspended";
      return Response.json({ id: backend.id, state });
    }
    return Response.json({ ...backend, state });
  });
  vi.stubGlobal("fetch", request);
  const user = userEvent.setup();
  render(<AgentSession id={backend.id} />);
  expect(await screen.findByText(backend.workDir)).toBeInTheDocument();
  expect(screen.getByRole("link", { name: "Back to Agents" })).toHaveAttribute("href", "#/agents");
  await user.click(screen.getByRole("button", { name: "Open local session" }));
  expect(request).toHaveBeenCalledWith("/api/v1/agents/worker%2F17/terminal", { method: "POST" });
  expect(await screen.findByText("Opened Worker 17 in the host terminal.")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Stop session" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Cancel" }));
  expect(request.mock.calls.some(([url]) => url.endsWith("/stop"))).toBe(false);
  await user.click(screen.getByRole("button", { name: "Stop session" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Stop session" }));
  expect(request).toHaveBeenCalledWith("/api/v1/agents/worker%2F17/stop", { method: "POST" });
  expect(await screen.findByText(/Stopped Worker 17/)).toBeVisible();
  // The console stays on the page with its last screen.
  expect(screen.getByRole("group", { name: "Console of Worker 17" })).toBeInTheDocument();
  expect(screen.getAllByText("Suspended").length).toBeGreaterThan(0);
  expect(screen.queryByRole("button", { name: "Stop session" })).not.toBeInTheDocument();
});

it("keeps a failed stop in the confirmation with the server's message", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url.endsWith("/console") ? Response.json(consoleGrant) : url.endsWith("/stop")
    ? Response.json({ message: "This session changed." }, { status: 409 }) : Response.json(backend)));
  render(<AgentSession id={backend.id} />);
  await user.click(await screen.findByRole("button", { name: "Stop session" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Stop session" }));
  expect(await within(screen.getByRole("dialog")).findByText("This session changed.")).toBeInTheDocument();
  expect(within(screen.getByRole("dialog")).getByRole("button", { name: "Stop session" })).toBeEnabled();
});

it("shows a short error with technical details, then an empty list after Retry", async () => {
  const request = vi.fn().mockResolvedValueOnce(Response.json({ error: "gc_unavailable", message: "Gas City could not be read.", detail: "gc session list: exit status 1" }, { status: 502 }))
    .mockResolvedValueOnce(Response.json({ agents: [] }));
  vi.stubGlobal("fetch", request);
  render(<Agents />);
  const alert = await screen.findByRole("alert");
  expect(alert).toHaveTextContent("Gas City could not be read.");
  expect(within(alert).getByText("Technical details")).toBeInTheDocument();
  expect(screen.getByText(/^Offline/)).toBeVisible();
  await userEvent.click(within(alert).getByRole("button", { name: "Retry" }));
  expect(await screen.findByText(/No agents running/)).toBeInTheDocument();
});

it("shows each session's model and reasoning effort and where each was read", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url.startsWith("/api/v1/agents?")
    ? Response.json({ agents: [
      { ...backend, model: "fixture-large", modelSource: "recorded", effort: "high", effortSource: "recorded" },
      { ...backend, id: "worker-8", name: "Worker 8", model: "fixture-small", modelSource: "configured", effort: "low", effortSource: "recorded" },
      { ...backend, id: "worker-9", name: "Worker 9" },
    ] })
    : url.endsWith("/console") ? Response.json(consoleGrant)
    : Response.json({ ...backend, model: "fixture-large", modelSource: "configured", effort: "medium", effortSource: "configured" })));
  const view = render(<Agents query="" />);
  expect(await screen.findByText("fixture-large")).toBeInTheDocument();
  expect(screen.getByText("high effort · recorded")).toBeInTheDocument();
  expect(screen.getByText("low effort · model configured at launch, effort recorded")).toBeInTheDocument();
  expect(screen.getByRole("columnheader", { name: /Model · effort/ })).toBeInTheDocument();
  view.unmount();
  render(<AgentSession id={backend.id} />);
  expect(await screen.findByText("fixture-large (configured at launch)")).toBeInTheDocument();
  expect(screen.getByText("medium (configured at launch)")).toBeInTheDocument();
});

it("watches the console of a running session at once, and shows none for one that does not run", async () => {
  const request = vi.fn(async (url: string) => url.endsWith("/console") ? Response.json(consoleGrant) : Response.json(backend));
  vi.stubGlobal("fetch", request);
  const view = render(<AgentSession id={backend.id} />);
  expect(await screen.findByRole("group", { name: "Console of Worker 17" })).toBeInTheDocument();
  expect(request).toHaveBeenCalledWith("/api/v1/agents/worker%2F17/console", { method: "POST" });
  view.unmount();
  const asleep = vi.fn(async () => Response.json({ ...backend, state: "asleep" }));
  vi.stubGlobal("fetch", asleep);
  render(<AgentSession id={backend.id} />);
  expect(await screen.findByText("Asleep")).toBeInTheDocument();
  expect(screen.queryByRole("heading", { name: "Console" })).toBeNull();
  expect(asleep).toHaveBeenCalledTimes(1);
});
