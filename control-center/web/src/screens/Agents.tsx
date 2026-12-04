import { useEffect, useState } from "react";
import { isLocalOrigin } from "../api/localOrigin";
import type { components } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, DataTable, KeyValue, Link, Loader, PageHeader,
  Panel, Pill, Row, Select, Stack,
} from "../design-system";

type Session = components["schemas"]["AgentSession"];

async function ensureSuccess(response: Response, fallback: string) {
  if (response.ok) return;
  const body = await response.json().catch(() => ({}));
  throw new Error(typeof body?.message === "string" ? body.message : fallback);
}

// Keep visible sessions current without polling from a background tab or
// replacing the table with a spinner during refreshes.
function useAgentResource<T>(endpoint: string, failure: string) {
  const [data, setData] = useState<T>();
  const [error, setError] = useState("");
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    async function read() {
      try {
        const response = await fetch(endpoint, { signal: controller.signal });
        await ensureSuccess(response, failure);
        const value: T = await response.json();
        if (!controller.signal.aborted) { setData(value); setError(""); }
      } catch (e) {
        if (!controller.signal.aborted) setError((e as Error).message);
      } finally {
        if (!controller.signal.aborted) timer = setTimeout(refreshVisible, 15000);
      }
    }
    function refreshVisible() {
      if (document.hidden) timer = setTimeout(refreshVisible, 15000);
      else void read();
    }
    void read();
    return () => { controller.abort(); clearTimeout(timer); };
  }, [endpoint, failure, revision]);
  return { data, setData, error, refresh: () => setRevision(n => n + 1) };
}

function SessionState({ state }: { state: string }) {
  const tone = state === "quarantined" || state === "failed" ? "bad"
    : ["active", "awake", "creating", "draining"].includes(state) ? "wait" : "idle";
  return <Pill tone={tone}>{state}</Pill>;
}

function FeatureLink({ id }: { id: string }) {
  return <Link href={`#/features/${encodeURIComponent(id)}`}>{id}</Link>;
}

export function Agents() {
  const [filter, setFilter] = useState("active");
  return <AgentDirectory key={filter} filter={filter} setFilter={setFilter} />;
}

const sessionStates = ["active", "asleep", "suspended", "start-pending", "creating", "draining", "failed-create", "archived", "quarantined", "closed"];

function AgentDirectory({filter, setFilter}: {filter: string, setFilter: (state: string) => void}) {
  const { data, error, refresh } = useAgentResource<components["schemas"]["AgentSessionList"]>(
    `/api/v1/agents?state=${encodeURIComponent(filter)}`, "Could not read agent sessions."
  );
  return <Stack>
    <PageHeader title="Agents" actions={<Button onClick={refresh}>Refresh</Button>} />
    {error && <Banner tone="bad">{error}</Banner>}
    {!data && !error && <Loader label="Reading agent sessions" />}
    <Panel title="Sessions"><Stack>
      <Select label="Session state" value={filter} onChange={setFilter}
        options={[{value: "all", label: "All states"}, ...sessionStates.map(value => ({ value, label: value }))]} />
      {data && <DataTable label="Agent sessions" defaultSort={{ key: "name", direction: "ascending" }}
        rows={data.agents}
        empty={filter === "active" ? "No agents running." : filter === "all" ? "No agent sessions on this rig." : "No sessions in this state."} columns={[
        { key: "name", label: "Session", sortable: true, render: session =>
            <Link href={`#/agents/${encodeURIComponent(session.id)}`}>{session.name || session.id}</Link> },
          { key: "role", label: "Role", sortable: true },
          { key: "state", label: "State", sortable: true, render: session => <SessionState state={session.state} /> },
          { key: "rig", label: "Rig", sortable: true },
          { key: "runId", label: "Feature", render: session => session.runId ? <FeatureLink id={session.runId} /> : "—" },
          { key: "unitId", label: "Unit", render: session => session.unitId || "—" },
        ]} />}
    </Stack></Panel>
  </Stack>;
}

export function AgentSession({ id }: { id: string }) {
  return <SessionDetails key={id} id={id} />;
}

function SessionDetails({ id }: { id: string }) {
  const endpoint = `/api/v1/agents/${encodeURIComponent(id)}`;
  const { data: session, setData: setSession, error, refresh } = useAgentResource<Session>(endpoint, "Could not read this agent session.");
  const [confirm, setConfirm] = useState(false);
  const [pending, setPending] = useState("");
  const [notice, setNotice] = useState("");
  const [actionError, setActionError] = useState("");
  const active = session?.state === "active";
  async function act(action: "terminal" | "stop") {
    setPending(action);
    setActionError("");
    setNotice("");
    try {
      const response = await fetch(endpoint + "/" + action, { method: "POST" });
      await ensureSuccess(response, action === "stop" ? "Could not stop the session." : "Could not open the local session.");
      if (action === "stop") {
        const result: components["schemas"]["AgentStopResult"] = await response.json();
        if (result.id !== id) throw new Error("The stop result belongs to another session.");
        setSession(current => current && { ...current, state: result.state });
        setConfirm(false);
        refresh();
      } else {
        setNotice("Opened the session in the host terminal.");
      }
    } catch (e) {
      setActionError((e as Error).message);
      setConfirm(false);
    } finally {
      setPending("");
    }
  }
  return <Stack>
    <Link href="#/agents">All agents</Link>
    <PageHeader title="Agent session" actions={<Button onClick={refresh}>Refresh</Button>} />
    {error && <Banner tone="bad">{error}</Banner>}
    {actionError && <Banner tone="bad">{actionError}</Banner>}
    {notice && <Banner tone="idle">{notice}</Banner>}
    {!session && !error && <Loader label="Reading agent session" />}
    {session && <>
      <Panel title="Session details"><Stack>
        <KeyValue items={[
          { label: "Name", value: session.name || id },
          { label: "Session ID", value: session.id, data: true },
          { label: "State", value: <SessionState state={session.state} /> },
          { label: "Role", value: session.role },
          { label: "Rig", value: session.rig },
          ...(session.sessionName && session.sessionName !== session.name ? [{ label: "Runtime session", value: session.sessionName, data: true }] : []),
          { label: "Template", value: session.template, data: true },
          ...(session.provider ? [{ label: "Provider", value: session.provider }] : []),
          ...(session.title ? [{ label: "Task", value: session.title }] : []),
          ...(session.runId ? [{ label: "Feature", value: <FeatureLink id={session.runId} /> }] : []),
          ...(session.unitId ? [{ label: "Unit", value: session.unitId, data: true }] : []),
          ...(session.beadId ? [{ label: "Bead", value: session.beadId, data: true }] : []),
          ...(session.workDir ? [{ label: "Working directory", value: session.workDir, data: true }] : []),
          ...(session.createdAt ? [{ label: "Created", value: new Date(session.createdAt).toLocaleString() }] : []),
          ...(session.lastActiveAt ? [{ label: "Last active", value: new Date(session.lastActiveAt).toLocaleString() }] : []),
        ]} />
        {active && <Row>
          {isLocalOrigin(window.location.hostname) && <Button disabled={!!pending} onClick={() => void act("terminal")}>
            Open local session
          </Button>}
          <Button tone="danger" disabled={!!pending} onClick={() => setConfirm(true)}>Stop session</Button>
        </Row>}
      </Stack></Panel>
      <ConfirmDialog open={confirm && active} tone="danger" title="Stop this session?" confirmLabel="Stop session"
        loading={pending === "stop"} onCancel={() => setConfirm(false)} onConfirm={() => void act("stop")}>
        Gas City will suspend {session.name || id} and interrupt its current work.
      </ConfirmDialog>
    </>}
  </Stack>;
}
