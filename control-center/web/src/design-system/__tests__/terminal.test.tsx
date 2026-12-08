import { act, render, screen, waitFor } from "@testing-library/react";
import { createRef } from "react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Button } from "../Button";
import { TerminalView, type TerminalViewHandle } from "../TerminalView";

// xterm.js draws with layout and canvas measurements jsdom does not have;
// the component is tested against a stand-in with the same surface.
const fake = vi.hoisted(() => ({
  fail: false,
  terminals: [] as FakeTerminal[],
}));

interface FakeTerminal {
  options: Record<string, unknown>;
  written: (string | Uint8Array)[];
  cols: number;
  rows: number;
  disposed: boolean;
  data?: (data: string) => void;
  binary?: (data: string) => void;
  resize?: (size: { cols: number; rows: number }) => void;
}

vi.mock("@xterm/xterm", () => ({
  Terminal: class {
    options: Record<string, unknown>;
    written: (string | Uint8Array)[] = [];
    cols = 80;
    rows = 24;
    disposed = false;
    data?: (data: string) => void;
    binary?: (data: string) => void;
    resize?: (size: { cols: number; rows: number }) => void;
    constructor(options: Record<string, unknown>) {
      if (fake.fail) throw new Error("no canvas");
      this.options = options;
      fake.terminals.push(this as FakeTerminal);
    }
    loadAddon() {}
    open() {}
    write(data: string | Uint8Array) { this.written.push(data); }
    reset() { this.written = []; }
    focus() {}
    dispose() { this.disposed = true; }
    onData(fn: (data: string) => void) { this.data = fn; return { dispose() {} }; }
    onBinary(fn: (data: string) => void) { this.binary = fn; return { dispose() {} }; }
    onResize(fn: (size: { cols: number; rows: number }) => void) { this.resize = fn; return { dispose() {} }; }
  },
}));
vi.mock("@xterm/addon-fit", () => ({ FitAddon: class { fit() {} } }));
vi.mock("@xterm/xterm/css/xterm.css", () => ({}));

beforeEach(() => {
  fake.fail = false;
  fake.terminals = [];
});

describe("TerminalView", () => {
  it("names the terminal and says how it is connected, in words", async () => {
    const { container } = render(
      <TerminalView label="Terminal for run shop-12" state="connected" detail="bulletfarm-shop-12-4f0c2a9e81d3"
        actions={<Button size="sm">Reconnect</Button>} />,
    );
    expect(screen.getByRole("group", { name: "Terminal for run shop-12" })).toBeInTheDocument();
    expect(screen.getByText("attached")).toBeInTheDocument();
    expect(screen.getByText("bulletfarm-shop-12-4f0c2a9e81d3")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Reconnect" })).toBeInTheDocument();
    await waitFor(() => expect(fake.terminals).toHaveLength(1));
    await expectNoA11yViolations(container);
  });

  it.each([
    ["connecting", "connecting"],
    ["disconnected", "disconnected"],
  ] as const)("shows %s as a word", (state, word) => {
    render(<TerminalView label="Terminal" state={state} />);
    expect(screen.getByText(word)).toBeInTheDocument();
  });

  it("keeps output written before the emulator loads, and sends keystrokes as UTF-8 bytes", async () => {
    const view = createRef<TerminalViewHandle>();
    const onInput = vi.fn();
    const onResize = vi.fn();
    render(<TerminalView ref={view} label="Terminal" state="connected" onInput={onInput} onResize={onResize} />);
    act(() => view.current?.write("early"));
    await waitFor(() => expect(fake.terminals).toHaveLength(1));
    const term = fake.terminals[0] as FakeTerminal;
    expect(term.written).toEqual(["early"]);
    expect(onResize).toHaveBeenCalledWith({ cols: 80, rows: 24 });
    view.current?.write(new Uint8Array([104, 105]));
    expect(term.written).toHaveLength(2);

    term.data?.("é");
    expect(Array.from(onInput.mock.calls[0]?.[0] as Uint8Array)).toEqual([0xc3, 0xa9]);
    term.binary?.("\x1b\xff");
    expect(Array.from(onInput.mock.calls[1]?.[0] as Uint8Array)).toEqual([0x1b, 0xff]);
    term.resize?.({ cols: 132, rows: 40 });
    expect(onResize).toHaveBeenLastCalledWith({ cols: 132, rows: 40 });
  });

  it("takes its colours and face from the tokens", async () => {
    render(<TerminalView label="Terminal" state="connected" />);
    await waitFor(() => expect(fake.terminals).toHaveLength(1));
    const options = (fake.terminals[0] as FakeTerminal).options;
    expect(options).toHaveProperty("theme");
    expect(options).toHaveProperty("fontFamily");
    expect(typeof options.fontSize).toBe("number");
  });

  it("disposes the emulator when it leaves the page", async () => {
    const { unmount } = render(<TerminalView label="Terminal" state="connected" />);
    await waitFor(() => expect(fake.terminals).toHaveLength(1));
    unmount();
    expect((fake.terminals[0] as FakeTerminal).disposed).toBe(true);
  });

  it("says so when the browser cannot start the emulator", async () => {
    fake.fail = true;
    render(<TerminalView label="Terminal" state="disconnected" />);
    expect(await screen.findByText(/could not start the terminal/i)).toBeInTheDocument();
  });
});
