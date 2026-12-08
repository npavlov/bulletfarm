import { useCallback, useEffect, useRef, useState } from "react";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import {
  Banner, Button, ConfirmDialog, KeyValue, Loader, Mono, Panel, Row, Stack, Text, TerminalView,
  type TerminalViewHandle, type TerminalViewState,
} from "../design-system";

type Session = components["schemas"]["RunTerminalSession"];
type Launcher = components["schemas"]["RunTerminalLaunch"]["open"];

interface Failure {
  code: string;
  message: string;
}

class RequestFailure extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

async function post<T>(path: string, body?: unknown): Promise<T | undefined> {
  const response = await fetch(path, {
    method: "POST",
    headers: body === undefined ? undefined : { "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (response.status === 204) return undefined;
  const data: { error?: string; message?: string } = await response.json().catch(() => ({}));
  if (!response.ok) throw new RequestFailure(data.error ?? "failed", data.message || `The request failed (HTTP ${response.status}).`);
  return data as T;
}

/** `harness`: starts a model session, so it is confirmed first. */
const launchers: { open: Launcher; label: string; done: string; harness?: string }[] = [
  { open: "shell", label: "Shell", done: "Opened a new shell window in the session." },
  { open: "claude", label: "Claude Code…", harness: "Claude Code", done: "Started Claude Code in a new window of the session." },
  { open: "codex", label: "Codex…", harness: "Codex", done: "Started Codex in a new window of the session." },
  { open: "ide", label: "Open IDE", done: "Opened the desktop IDE on the worktree folder." },
];

function failureBanner(failure: Failure, retry: () => void) {
  const again = <Button size="sm" onClick={retry}>Try again</Button>;
  switch (failure.code) {
    case "local_terminal_only":
      return <Banner tone="idle">The terminal is served only to the panel opened on the host machine. {failure.message}</Banner>;
    case "no_worktree":
      return <Banner tone="idle">This run has no assigned worktree on this host, so there is nothing to open a terminal in.</Banner>;
    case "tmux_missing":
      return <Banner tone="bad" action={again}>tmux is not installed on the host. Install tmux, then try again.</Banner>;
    default:
      return <Banner tone="bad" action={again}>{failure.message}</Banner>;
  }
}

/**
 * The run's tmux session in the browser. Served only to the local panel:
 * the token request and the WebSocket are refused for any other device.
 */
export function RunTerminal({ id }: { id: string }) {
  const local = isLocalOrigin(window.location.hostname);
  const base = `/api/v1/runs/${encodeURIComponent(id)}/terminal`;
  const view = useRef<TerminalViewHandle>(null);
  const socket = useRef<WebSocket | null>(null);
  const size = useRef({ cols: 80, rows: 24 });
  const [session, setSession] = useState<Session>();
  const [state, setState] = useState<TerminalViewState>("connecting");
  const [preparing, setPreparing] = useState(false);
  const [closed, setClosed] = useState("");
  const [failure, setFailure] = useState<Failure>();
  const [launching, setLaunching] = useState<Launcher | "host">();
  const [notice, setNotice] = useState("");
  const [launchError, setLaunchError] = useState("");
  const [confirming, setConfirming] = useState<(typeof launchers)[number]>();

  const connect = useCallback(async () => {
    socket.current?.close();
    socket.current = null;
    setPreparing(true);
    setFailure(undefined);
    setClosed("");
    setState("connecting");
    let prepared: Session | undefined;
    try {
      prepared = await post<Session>(`${base}/session`);
    } catch (err) {
      setFailure(err instanceof RequestFailure ? { code: err.code, message: err.message } : { code: "failed", message: "Could not reach the control center." });
      setState("disconnected");
      return;
    } finally {
      setPreparing(false);
    }
    if (!prepared) return;
    setSession(prepared);
    const scheme = window.location.protocol === "https:" ? "wss" : "ws";
    const ws = new WebSocket(`${scheme}://${window.location.host}${base}/stream?token=${encodeURIComponent(prepared.token)}`);
    ws.binaryType = "arraybuffer";
    socket.current = ws;
    ws.onopen = () => {
      if (socket.current !== ws) return;
      view.current?.reset();
      setState("connected");
      ws.send(JSON.stringify({ type: "resize", ...size.current }));
      view.current?.focus();
    };
    ws.onmessage = (event: MessageEvent) => {
      if (event.data instanceof ArrayBuffer) view.current?.write(new Uint8Array(event.data));
    };
    ws.onclose = (event: CloseEvent) => {
      if (socket.current !== ws) return;
      socket.current = null;
      setState("disconnected");
      setClosed(event.reason === "detached"
        ? "The tmux client detached: the session was detached by hand or ended. Its windows keep running unless the session ended."
        : "The connection to the session closed. The session keeps running on the host.");
    };
  }, [base]);

  useEffect(() => {
    if (!local) return;
    void connect();
    return () => {
      const ws = socket.current;
      socket.current = null;
      ws?.close();
    };
  }, [local, connect]);

  function send(data: Uint8Array) {
    if (socket.current?.readyState === WebSocket.OPEN) socket.current.send(data);
  }

  function resize(next: { cols: number; rows: number }) {
    size.current = next;
    if (socket.current?.readyState === WebSocket.OPEN) socket.current.send(JSON.stringify({ type: "resize", ...next }));
  }

  async function launch(open: Launcher) {
    setConfirming(undefined);
    setLaunching(open);
    setNotice("");
    setLaunchError("");
    try {
      await post(`${base}/launch`, { open });
      setNotice(launchers.find((l) => l.open === open)?.done ?? "Opened.");
      if (open !== "ide" && state === "disconnected") void connect();
      else view.current?.focus();
    } catch (err) {
      setLaunchError(err instanceof Error ? err.message : "Could not open it.");
    } finally {
      setLaunching(undefined);
    }
  }

  async function openHost() {
    setLaunching("host");
    setNotice("");
    setLaunchError("");
    try {
      await post(base);
      setNotice("Opened the session in a terminal window on the host.");
    } catch (err) {
      setLaunchError(err instanceof Error ? err.message : "Could not open a host terminal.");
    } finally {
      setLaunching(undefined);
    }
  }

  if (!local) {
    return <Panel title="Feature terminal">
      <Banner tone="idle">Open the panel on the host machine to use the feature terminal. It is never served to another device.</Banner>
    </Panel>;
  }

  const unusable = failure?.code === "no_worktree" || failure?.code === "local_terminal_only";
  return <Panel title="Feature terminal"><Stack>
    {!unusable && <Row>
      {launchers.map((l) => (
        <Button key={l.open} size="sm" tone={l.open === "shell" ? "primary" : "secondary"}
          disabled={Boolean(launching) || (l.open !== "ide" && failure?.code === "tmux_missing")}
          loading={launching === l.open} onClick={() => l.harness ? setConfirming(l) : void launch(l.open)}>{l.label}</Button>
      ))}
      <Button size="sm" tone="ghost" disabled={Boolean(launching) || failure?.code === "tmux_missing"}
        loading={launching === "host"} onClick={() => void openHost()}>Open in host terminal</Button>
    </Row>}
    {notice && <Banner tone="idle">{notice}</Banner>}
    {launchError && <Banner tone="bad" focusOnChange>{launchError}</Banner>}
    {failure && failureBanner(failure, () => void connect())}
    {preparing && !session && <Loader label="Preparing the run's tmux session" />}
    {session && <>
      <TerminalView ref={view} label={`Terminal for run ${id}`} state={state} detail={session.session}
        onInput={send} onResize={resize}
        actions={state === "disconnected"
          ? <Button size="sm" tone="secondary" loading={preparing} onClick={() => void connect()}>Reconnect</Button>
          : undefined} />
      {state === "disconnected" && closed && <Banner tone="idle">{closed}</Banner>}
      <KeyValue items={[
        { label: "Session", value: session.session, data: true },
        { label: "Worktree", value: session.worktree, data: true },
        { label: "Other clients", value: session.attachedClients === 0 ? "none" : `${session.attachedClients} attached`, data: true },
      ]} />
      <Mono variant="block" label="Attach from a host terminal">{session.attachCommand}</Mono>
    </>}
    {confirming?.harness && <ConfirmDialog open title={`Start ${confirming.harness}?`} confirmLabel={`Start ${confirming.harness}`}
      onCancel={() => setConfirming(undefined)} onConfirm={() => void launch(confirming.open)}>
      <Stack gap={2}>
        <Text>Starts {confirming.harness}, your own harness, in a new window of this run&apos;s tmux session, in its worktree.</Text>
        <Text variant="muted">It runs under your {confirming.harness} login and may spend tokens on your account as you work with it.</Text>
      </Stack>
    </ConfirmDialog>}
  </Stack></Panel>;
}
