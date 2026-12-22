import { act, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { FakeSocket } from "../test/socket";
import { Terminal } from "../test/xterm";
import { AgentConsole } from "./AgentConsole";

vi.mock("@xterm/xterm", async () => await import("../test/xterm"));
vi.mock("@xterm/addon-fit", () => ({ FitAddon: class { fit() {} } }));
vi.mock("@xterm/xterm/css/xterm.css", () => ({}));

const grant = { agentId: "hq-2b", session: "security-2", token: "one time/token", expiresAt: "2026-12-08T12:00:30Z" };
const picture = { type: "screen", cols: 91, rows: 2, lines: ["thinking", "> "], cursorCol: 2, cursorRow: 1, cursorVisible: true };

async function socket(index = 0): Promise<FakeSocket> {
  await waitFor(() => expect(FakeSocket.instances.length).toBeGreaterThan(index));
  return FakeSocket.instances[index] as FakeSocket;
}

beforeEach(() => {
  FakeSocket.instances = [];
  Terminal.last = undefined;
  vi.stubGlobal("WebSocket", FakeSocket);
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(grant)));
});
afterEach(() => vi.unstubAllGlobals());

it("draws the agent's screens at the agent's size and sends nothing", async () => {
  const user = userEvent.setup();
  const view = render(<AgentConsole id="hq-2b" name="Security" />);
  const ws = await socket();
  expect(fetch).toHaveBeenCalledWith("/api/v1/agents/hq-2b/console", { method: "POST" });
  expect(ws.url).toMatch(/\/api\/v1\/agents\/hq-2b\/console\/stream\?token=one%20time%2Ftoken$/);
  await waitFor(() => expect(Terminal.last).toBeDefined());
  act(() => ws.receive(picture));
  expect(screen.getByText("watching")).toBeInTheDocument();
  expect(Terminal.last).toMatchObject({ cols: 91, rows: 2 });
  expect(Terminal.last?.written.at(-1)).toContain("thinking\r\n> ");
  await user.click(screen.getByRole("group", { name: "Console of Security" }));
  await user.keyboard("rm -rf work{Enter}");
  await user.paste("pasted");
  expect(ws.sent).toEqual([]);
  view.unmount();
  expect(ws.closed).toBe(true);
  expect(ws.sent).toEqual([]);
});

it("says when the agent finished and keeps its last screen", async () => {
  render(<AgentConsole id="hq-2b" name="Security" />);
  const ws = await socket();
  await waitFor(() => expect(Terminal.last).toBeDefined());
  act(() => { ws.receive(picture); ws.receive({ type: "ended" }); ws.drop(); });
  expect(screen.getByText("ended")).toBeInTheDocument();
  expect(screen.getByText("The agent finished. This is its last screen.")).toBeInTheDocument();
  expect(Terminal.last?.written).toHaveLength(1);
  expect(screen.queryByRole("button", { name: "Reconnect" })).toBeNull();
});

it("offers to reconnect when only the connection closed", async () => {
  render(<AgentConsole id="hq-2b" name="Security" />);
  const ws = await socket();
  act(() => { ws.receive(picture); ws.drop(); });
  expect(screen.getByText("disconnected")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", { name: "Reconnect" }));
  const next = await socket(1);
  act(() => next.receive(picture));
  expect(screen.getByText("watching")).toBeInTheDocument();
});

it("explains an agent that does not run, without a dead console", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ error: "agent_inactive", message: "The agent is not running, so it has no console." }, { status: 409 })));
  render(<AgentConsole id="hq-2b" name="Security" />);
  expect(await screen.findByText("The agent is not running, so it has no console.")).toBeInTheDocument();
  expect(screen.queryByRole("group", { name: "Console of Security" })).toBeNull();
  expect(FakeSocket.instances).toHaveLength(0);
});
