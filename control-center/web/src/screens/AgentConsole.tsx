import { useCallback, useEffect, useRef, useState, type ReactNode } from "react";
import { ApiError, problem, requestJSON } from "../api/client";
import { isLocalOrigin } from "../api/localOrigin";
import type { components } from "../api/schema";
import { Banner, Button, Panel, Stack, TerminalView, Text, type TerminalViewHandle, type TerminalViewState } from "../design-system";

type Console = components["schemas"]["AgentConsole"];
type ConsoleEvent = components["schemas"]["AgentConsoleEvent"];

/**
 * A running agent's console, read-only: the service sends pictures of the
 * agent's screen, and this view sends nothing back. Served only to the local
 * panel. When the agent finishes, its last screen stays.
 */
export function AgentConsole({ id, name, actions }: { id: string; name: string; actions?: ReactNode }) {
  const local = isLocalOrigin(window.location.hostname);
  const path = `/api/v1/agents/${encodeURIComponent(id)}/console`;
  const view = useRef<TerminalViewHandle>(null);
  const socket = useRef<WebSocket | null>(null);
  const attempt = useRef(0);
  const [session, setSession] = useState("");
  const [state, setState] = useState<TerminalViewState>("connecting");
  const [failure, setFailure] = useState<{ code: string; message: string; detail?: string }>();

  const leave = useCallback(() => {
    attempt.current += 1;
    const ws = socket.current;
    socket.current = null;
    ws?.close();
  }, []);

  const connect = useCallback(async () => {
    leave();
    const mine = attempt.current;
    setFailure(undefined);
    setState("connecting");
    let prepared: Console;
    try {
      prepared = await requestJSON<Console>(path, { method: "POST" }, "Could not open the agent's console.");
    } catch (e) {
      if (attempt.current !== mine) return;
      setFailure({ code: e instanceof ApiError ? e.code : "", ...problem(e, "Could not open the agent's console.") });
      setState("disconnected");
      return;
    }
    if (attempt.current !== mine) return;
    setSession(prepared.session);
    const scheme = window.location.protocol === "https:" ? "wss" : "ws";
    const ws = new WebSocket(`${scheme}://${window.location.host}${path}/stream?token=${encodeURIComponent(prepared.token)}`);
    socket.current = ws;
    let ended = false;
    ws.onmessage = (message: MessageEvent) => {
      if (socket.current !== ws || typeof message.data !== "string") return;
      const event = JSON.parse(message.data) as ConsoleEvent;
      if (event.type === "ended") {
        ended = true;
        setState("ended");
        return;
      }
      setState("watching");
      view.current?.show({
        cols: event.cols ?? 80, rows: event.rows ?? 24, lines: event.lines ?? [],
        cursor: event.cursorVisible ? { col: event.cursorCol ?? 0, row: event.cursorRow ?? 0 } : undefined,
      });
    };
    ws.onclose = () => {
      if (socket.current !== ws) return;
      socket.current = null;
      if (!ended) setState("disconnected");
    };
  }, [leave, path]);

  useEffect(() => {
    if (!local) return;
    void connect();
    return leave;
  }, [local, connect, leave]);

  const reconnect = <Button size="sm" onClick={() => void connect()}>Reconnect</Button>;
  const inactive = failure?.code === "agent_inactive" || failure?.code === "not_found";
  return <Panel title="Console" actions={actions}>
    {!local ? <Banner tone="idle">Open the panel on the host machine to watch the agent&apos;s console. It is never served to another device.</Banner>
      : <Stack>
        {failure && <Banner tone={inactive ? "idle" : "bad"} detail={failure.detail} action={inactive ? undefined : reconnect}>
          {inactive && session ? "The agent finished. This is its last screen." : failure.message}
        </Banner>}
        {state === "ended" && <Banner tone="idle">The agent finished. This is its last screen.</Banner>}
        {state === "disconnected" && !failure && <Banner tone="idle" action={reconnect}>The connection closed. The agent is not affected by it.</Banner>}
        {(session || !failure) && <TerminalView ref={view} readOnly label={`Console of ${name}`} state={state} detail={session || undefined} />}
        <Text variant="small">Read-only: nothing typed here reaches the agent.</Text>
      </Stack>}
  </Panel>;
}
