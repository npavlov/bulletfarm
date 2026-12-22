import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { FakeSocket } from "../test/socket";
import { RunAgents } from "./RunAgents";

vi.mock("@xterm/xterm", async () => await import("../test/xterm"));
vi.mock("@xterm/addon-fit", () => ({ FitAddon: class { fit() {} } }));
vi.mock("@xterm/xterm/css/xterm.css", () => ({}));

const running = {
  id: "c-two", sessionId: "hq-2b", role: "security", unitId: "checkout-recovery", step: "implement", attempt: 2, running: true, state: "active",
  model: "fixture-large", modelSource: "configured", effort: "high", effortSource: "configured",
  startedAt: "2026-12-08T10:00:00Z", lastActiveAt: "2026-12-08T10:20:00Z",
};
const finished = {
  id: "c-plan", sessionId: "hq-1", role: "architect", step: "plan", attempt: 1, running: false, result: "pass",
  startedAt: "2026-12-08T09:00:00Z", finishedAt: "2026-12-08T09:30:00Z", lastActiveAt: "2026-12-08T09:30:00Z",
};
const old = { id: "gone", sessionId: "hq-0", role: "qa-planner", running: false };

function stub(list: object) {
  const request = vi.fn(async (url: string) => url.endsWith("/console")
    ? Response.json({ agentId: "hq-2b", session: "security-2", token: "t", expiresAt: "2026-12-08T12:00:30Z" })
    : Response.json({ runId: "shop-12", waitingFor: "", ...list }));
  vi.stubGlobal("fetch", request);
  return request;
}

beforeEach(() => {
  FakeSocket.instances = [];
  vi.stubGlobal("WebSocket", FakeSocket);
});
afterEach(() => vi.unstubAllGlobals());

it("lists who works on the run and who worked, and opens the console of one at work", async () => {
  const user = userEvent.setup();
  const request = stub({ agents: [running, finished, old] });
  render(<RunAgents run="shop-12" />);
  const table = await screen.findByRole("table", { name: "Agents of this run" });
  await within(table).findByText("checkout-recovery");
  const rows = within(table).getAllByRole("row").slice(1);
  expect(rows).toHaveLength(3);
  expect(rows[0]).toHaveTextContent("Implement, attempt 2");
  expect(rows[0]).toHaveTextContent("Running");
  expect(rows[0]).toHaveTextContent("fixture-large");
  expect(rows[0]).toHaveTextContent("high effort · configured at launch");
  expect(within(rows[0] as HTMLElement).getByRole("link", { name: "Security" })).toHaveAttribute("href", "#/agents/hq-2b");
  expect(rows[1]).toHaveTextContent("Passed");
  expect(within(rows[1] as HTMLElement).queryByRole("button")).toBeNull();
  expect(rows[2]).toHaveTextContent("QA planner");
  expect(rows[2]).toHaveTextContent("Finished");
  expect(screen.queryByText(/No agent is running/)).toBeNull();
  expect(request.mock.calls.map(([url]) => url)).toEqual(["/api/v1/runs/shop-12/agents"]);

  await user.click(screen.getByRole("button", { name: "Watch" }));
  expect(await screen.findByRole("group", { name: "Console of Security, checkout-recovery" })).toBeInTheDocument();
  expect(request).toHaveBeenLastCalledWith("/api/v1/agents/hq-2b/console", { method: "POST" });
  await user.click(screen.getByRole("button", { name: "Close console" }));
  expect(screen.queryByRole("heading", { name: "Console" })).toBeNull();
  expect(FakeSocket.instances.every(ws => ws.closed && ws.sent.length === 0)).toBe(true);
});

it("says plainly that nobody runs and what the run waits for", async () => {
  stub({ agents: [finished], waitingFor: "Operator approval of the reviewed design" });
  render(<RunAgents run="shop-12" />);
  expect(await screen.findByText("No agent is running. The run waits for: Operator approval of the reviewed design.")).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "Watch" })).toBeNull();
});

it("waits for nothing when the run is over, and keeps a failed read apart from an empty list", async () => {
  stub({ agents: [], waitingFor: "Nothing" });
  const view = render(<RunAgents run="shop-12" />);
  expect(await screen.findByText("No agent is running.")).toBeInTheDocument();
  expect(screen.getByText("No agent has worked on this run yet.")).toBeInTheDocument();
  view.unmount();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ error: "gc_unavailable", message: "Gas City could not be read." }, { status: 502 })));
  render(<RunAgents run="shop-13" />);
  expect(await screen.findByRole("alert")).toHaveTextContent("Gas City could not be read.");
  expect(screen.queryByText(/No agent/)).toBeNull();
});
