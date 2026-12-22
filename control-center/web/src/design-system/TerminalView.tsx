import { forwardRef, useEffect, useImperativeHandle, useRef, useState, type ReactNode } from "react";
import type { ITheme, Terminal } from "@xterm/xterm";
import { Pill } from "./Pill";
import styles from "./TerminalView.module.css";
import type { StateTone } from "./types";

export type TerminalViewState = "connecting" | "connected" | "watching" | "ended" | "disconnected";

/** One picture of a program's screen, for a read-only view. */
export interface TerminalScreen {
  cols: number;
  rows: number;
  /** The rows, top to bottom: text with colour sequences only. */
  lines: readonly string[];
  /** Where the cursor stands, from 0. Left out, no cursor shows. */
  cursor?: { col: number; row: number };
}

export interface TerminalViewHandle {
  /** Draw output from the program: bytes as received, or text. */
  write(data: Uint8Array | string): void;
  /** Read-only: replace the picture with this screen, at the program's own size. */
  show(screen: TerminalScreen): void;
  /** Clear the screen and scrollback, for a new connection. */
  reset(): void;
  /** Move keyboard focus into the terminal. */
  focus(): void;
}

export interface TerminalViewProps {
  /** Names the terminal for assistive technology: "Terminal for run demo-42". */
  label: string;
  /** The connection, shown as a word under the terminal. */
  state: TerminalViewState;
  /** A short note beside the state, such as the session name. */
  detail?: string;
  /**
   * Shows a program's screen and takes no input: no keystroke, paste or mouse
   * event leaves the view, and it keeps the program's size instead of fitting
   * its well. A wide screen scrolls inside the well.
   */
  readOnly?: boolean;
  /** Keystrokes and pastes, encoded as UTF-8 bytes for the program. */
  onInput?: (data: Uint8Array) => void;
  /** The terminal's size in character cells, after it fits its well. */
  onResize?: (size: { cols: number; rows: number }) => void;
  /** Controls under the terminal: "Reconnect". */
  actions?: ReactNode;
}

const stateTone: Record<TerminalViewState, StateTone> = {
  connecting: "wait",
  connected: "ok",
  watching: "ok",
  ended: "idle",
  disconnected: "idle",
};
const stateWord: Record<TerminalViewState, string> = {
  connecting: "connecting",
  connected: "attached",
  watching: "watching",
  ended: "ended",
  disconnected: "disconnected",
};

/** The terminal's colours and face, read from the tokens where it is drawn. */
function themeFrom(node: HTMLElement): { theme: ITheme; fontFamily: string; fontSize: number } {
  const style = getComputedStyle(node);
  const read = (name: string) => style.getPropertyValue(name).trim();
  const background = read("--bf-terminal-bg");
  return {
    theme: {
      background,
      foreground: read("--bf-terminal-text"),
      cursor: read("--bf-terminal-cursor"),
      cursorAccent: background,
      selectionBackground: read("--bf-terminal-selection"),
    },
    fontFamily: read("--bf-font-data") || "monospace",
    fontSize: Number.parseFloat(read("--bf-text-sm")) || 13,
  };
}

const encoder = new TextEncoder();

/** Draws one screen from its top left corner, without wrapping its last column. */
function draw(term: Terminal, { cols, rows, lines, cursor }: TerminalScreen) {
  if (term.cols !== cols || term.rows !== rows) term.resize(cols, rows);
  term.write("\x1b[?25l\x1b[?7l\x1b[0m\x1b[2J\x1b[H" + lines.slice(0, rows).join("\r\n") + "\x1b[0m"
    + (cursor ? `\x1b[${cursor.row + 1};${cursor.col + 1}H\x1b[?25h` : ""));
}

type Emulator = [typeof import("@xterm/xterm"), typeof import("@xterm/addon-fit")];
let emulator: Promise<Emulator> | undefined;

/** xterm.js is loaded once, on first use, so pages without a terminal never fetch it. */
function loadEmulator(): Promise<Emulator> {
  emulator ??= Promise.all([
    import("@xterm/xterm"),
    import("@xterm/addon-fit"),
    import("@xterm/xterm/css/xterm.css"),
  ]).then(
    ([xterm, fit]): Emulator => [xterm, fit],
    (err: unknown) => {
      emulator = undefined; // a failed download may succeed on the next attempt
      throw err;
    },
  );
  return emulator;
}

/**
 * A terminal emulator (xterm.js) in a sunken well, for a program the person
 * works in by hand. The screen connects it: output goes in through the
 * handle's `write`, keystrokes come out of `onInput`. With `readOnly` it only
 * shows the screens given to `show`.
 */
export const TerminalView = forwardRef<TerminalViewHandle, TerminalViewProps>(function TerminalView(
  { label, state, detail, readOnly = false, onInput, onResize, actions },
  ref,
) {
  const well = useRef<HTMLDivElement>(null);
  const terminal = useRef<Terminal | null>(null);
  const pending = useRef<(Uint8Array | string)[]>([]);
  const picture = useRef<TerminalScreen | undefined>(undefined);
  const handlers = useRef({ onInput, onResize });
  handlers.current = { onInput, onResize };
  const [failed, setFailed] = useState(false);

  useImperativeHandle(ref, () => ({
    write(data) {
      if (terminal.current) terminal.current.write(data);
      else pending.current.push(data);
    },
    show(screen) {
      picture.current = screen;
      if (terminal.current) draw(terminal.current, screen);
    },
    reset() {
      pending.current = [];
      picture.current = undefined;
      terminal.current?.reset();
    },
    focus() {
      terminal.current?.focus();
    },
  }), []);

  useEffect(() => {
    const node = well.current;
    if (!node) return;
    let disposed = false;
    const cleanups: (() => void)[] = [];
    void (async () => {
      try {
        const [{ Terminal }, { FitAddon }] = await loadEmulator();
        if (disposed) return;
        const look = themeFrom(node);
        const term = new Terminal({
          ...look, allowProposedApi: false,
          ...(readOnly ? { disableStdin: true, cursorBlink: false, scrollback: 0 } : { cursorBlink: true, scrollback: 5000 }),
        });
        const fit = readOnly ? undefined : new FitAddon();
        if (fit) term.loadAddon(fit);
        term.open(node);
        terminal.current = term;
        cleanups.push(() => {
          terminal.current = null;
          term.dispose();
        });
        // Night and Day: the tokens change under data-theme, the terminal follows.
        const themes = new MutationObserver(() => {
          term.options.theme = themeFrom(node).theme;
        });
        themes.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
        cleanups.push(() => themes.disconnect());
        if (!fit) {
          if (picture.current) draw(term, picture.current);
          return;
        }
        const input = term.onData((data) => handlers.current.onInput?.(encoder.encode(data)));
        // Some mouse reports are raw bytes, one per character.
        const binary = term.onBinary((data) =>
          handlers.current.onInput?.(Uint8Array.from(data, (c) => c.charCodeAt(0) & 0xff)),
        );
        const resized = term.onResize((size) => handlers.current.onResize?.(size));
        cleanups.push(() => { input.dispose(); binary.dispose(); resized.dispose(); });
        const refit = () => {
          try { fit.fit(); } catch { /* not laid out yet */ }
        };
        refit();
        handlers.current.onResize?.({ cols: term.cols, rows: term.rows });
        if (typeof ResizeObserver !== "undefined") {
          const observer = new ResizeObserver(refit);
          observer.observe(node);
          cleanups.push(() => observer.disconnect());
        }
        for (const data of pending.current) term.write(data);
        pending.current = [];
      } catch {
        if (!disposed) setFailed(true);
      }
    })();
    return () => {
      disposed = true;
      for (const cleanup of cleanups.reverse()) cleanup();
    };
  }, [readOnly]);

  return (
    <div className={styles.frame}>
      <div className={styles.well} ref={well} role="group" aria-label={label} data-read-only={readOnly || undefined} data-failed={failed || undefined}>
        {failed && <p className={styles.message}>This browser could not start the terminal.</p>}
      </div>
      <div className={styles.bar}>
        <span className={styles.status}>
          <Pill tone={stateTone[state]}>{stateWord[state]}</Pill>
          {detail && <span className={styles.detail}>{detail}</span>}
        </span>
        {actions && <span className={styles.actions}>{actions}</span>}
      </div>
    </div>
  );
});
