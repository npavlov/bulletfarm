import { act, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { RunTerminal } from "./RunTerminal";

const term = vi.hoisted(() => ({ written: [] as (string | Uint8Array)[] }));
vi.mock("@xterm/xterm", () => ({
  Terminal: class {
    cols = 100;
    rows = 30;
    options = {};
    loadAddon() {}
    open() {}
    write(data: string | Uint8Array) { term.written.push(data); }
    reset() {}
    focus() {}
    dispose() {}
    onData() { return { dispose() {} }; }
    onBinary() { return { dispose() {} }; }
    onResize() { return { dispose() {} }; }
  },
}));
vi.mock("@xterm/addon-fit", () => ({ FitAddon: class { fit() {} } }));
vi.mock("@xterm/xterm/css/xterm.css", () => ({}));

class FakeSocket {
  static OPEN = 1;
  static instances: FakeSocket[] = [];
  readyState = 0;
  binaryType = "blob";
  sent: (string | Uint8Array)[] = [];
  onopen: (() => void) | null = null;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: ((event: CloseEvent) => void) | null = null;
  constructor(readonly url: string) { FakeSocket.instances.push(this); }
  send(data: string | Uint8Array) { this.sent.push(data); }
  close() { this.readyState = 3; }
  open() { this.readyState = 1; this.onopen?.(); }
  receive(bytes: number[]) { this.onmessage?.({ data: new Uint8Array(bytes).buffer } as MessageEvent); }
  drop(reason: string) { this.readyState = 3; this.onclose?.({ reason } as CloseEvent); }
}

const session = {
  runId: "shop-12", session: "bulletfarm-shop-12-4f0c2a9e81d3", worktree: "/work/shop-12/run",
  attachedClients: 1, attachCommand: "tmux attach -t =bulletfarm-shop-12-4f0c2a9e81d3",
  token: "one-time-token", expiresAt: "2026-12-08T12:00:30Z",
};

function json(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

let fetchMock: ReturnType<typeof vi.fn>;

beforeEach(() => {
  FakeSocket.instances = [];
  term.written = [];
  vi.stubGlobal("WebSocket", FakeSocket);
  fetchMock = vi.fn(async (url: string) => {
    if (url.endsWith("/terminal/session")) return json(200, session);
    if (url.endsWith("/terminal/launch")) return json(200, { open: "claude", worktree: session.worktree, session: session.session });
    return new Response(null, { status: 204 });
  });
  vi.stubGlobal("fetch", fetchMock);
});

afterEach(() => {
  vi.unstubAllGlobals();
});

it("attaches the run's tmux session with a one-time token and relays it", async () => {
  render(<RunTerminal id="shop-12" />);
  expect(await screen.findByRole("group", { name: "Terminal for run shop-12" })).toBeInTheDocument();
  expect(fetchMock).toHaveBeenCalledWith("/api/v1/runs/shop-12/terminal/session", expect.objectContaining({ method: "POST" }));
  const ws = FakeSocket.instances[0] as FakeSocket;
  expect(ws.url).toBe(`ws://${window.location.host}/api/v1/runs/shop-12/terminal/stream?token=one-time-token`);
  expect(ws.binaryType).toBe("arraybuffer");
  expect(screen.getAllByText("bulletfarm-shop-12-4f0c2a9e81d3").length).toBeGreaterThan(0);
  expect(screen.getByRole("region", { name: "Attach from a host terminal" })).toHaveTextContent("tmux attach -t =bulletfarm-shop-12-4f0c2a9e81d3");
  expect(screen.getByText("1 attached")).toBeInTheDocument();

  act(() => ws.open());
  expect(screen.getByText("attached")).toBeInTheDocument();
  await waitFor(() => expect(ws.sent.some((m) => typeof m === "string" && m.includes('"type":"resize"'))).toBe(true));
  act(() => ws.receive([104, 105]));
  await waitFor(() => expect(term.written.some((d) => d instanceof Uint8Array && d.length === 2)).toBe(true));
});

it("opens launchers in the session and reconnects after a detach", async () => {
  const user = userEvent.setup();
  render(<RunTerminal id="shop-12" />);
  await screen.findByRole("group", { name: "Terminal for run shop-12" });
  for (const name of ["Shell", "Claude Code…", "Codex…", "Open IDE", "Open in host terminal"]) {
    expect(screen.getByRole("button", { name })).toBeEnabled();
  }
  // A harness starts a model session on the operator's account: it asks first, and Cancel starts nothing.
  const launches = () => fetchMock.mock.calls.filter(([url]) => String(url).endsWith("/terminal/launch"));
  await user.click(screen.getByRole("button", { name: "Codex…" }));
  const codex = screen.getByRole("dialog", { name: "Start Codex?" });
  expect(codex).toHaveTextContent("your own harness");
  expect(codex).toHaveTextContent("may spend tokens");
  await user.click(within(codex).getByRole("button", { name: "Cancel" }));
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(screen.getByRole("button", { name: "Codex…" })).toHaveFocus();
  expect(launches()).toHaveLength(0);
  await user.click(screen.getByRole("button", { name: "Claude Code…" }));
  await user.click(within(screen.getByRole("dialog", { name: "Start Claude Code?" })).getByRole("button", { name: "Start Claude Code" }));
  expect(fetchMock).toHaveBeenCalledWith("/api/v1/runs/shop-12/terminal/launch", expect.objectContaining({ body: JSON.stringify({ open: "claude" }) }));
  expect(await screen.findByText(/started claude code in a new window/i)).toBeInTheDocument();

  act(() => (FakeSocket.instances[0] as FakeSocket).drop("detached"));
  expect(screen.getByText("disconnected")).toBeInTheDocument();
  expect(screen.getByText(/the tmux client detached/i)).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "Reconnect" }));
  await waitFor(() => expect(FakeSocket.instances).toHaveLength(2));
});

it("explains a host without tmux and keeps only the IDE launcher", async () => {
  fetchMock.mockImplementation(async () => json(409, { error: "tmux_missing", message: "install tmux and try again" }));
  render(<RunTerminal id="shop-12" />);
  expect(await screen.findByText(/tmux is not installed on the host/i)).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Try again" })).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Shell" })).toBeDisabled();
  expect(screen.getByRole("button", { name: "Open IDE" })).toBeEnabled();
  expect(FakeSocket.instances).toHaveLength(0);
});

it("explains a run without a worktree and offers no launcher", async () => {
  fetchMock.mockImplementation(async () => json(409, { error: "no_worktree", message: "no assigned worktree for shop-12" }));
  render(<RunTerminal id="shop-12" />);
  expect(await screen.findByText(/no assigned worktree on this host/i)).toBeInTheDocument();
  expect(screen.queryByRole("button")).not.toBeInTheDocument();
});

it("reports a launcher that cannot start", async () => {
  const user = userEvent.setup();
  render(<RunTerminal id="shop-12" />);
  await screen.findByRole("group", { name: "Terminal for run shop-12" });
  fetchMock.mockImplementation(async () => json(409, { error: "ide_missing", message: "no desktop IDE found: install antigravity or code, or set BULLETFARM_IDE" }));
  await user.click(screen.getByRole("button", { name: "Open IDE" }));
  expect(await screen.findByText(/no desktop IDE found/i)).toBeInTheDocument();
});
