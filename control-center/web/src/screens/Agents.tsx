import { useEffect, useMemo, useState } from "react";
import { isLocalOrigin } from "../api/localOrigin";
import { problem, request, requestJSON } from "../api/client";
import { freshnessOf, useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, DataTable, FilterBar, Freshness, Grid, KeyValue, Link, Mono, PageHeader,
  Panel, Pill, SegmentedControl, Select, Stack, Text, Timestamp, useToast, type DataTableColumn,
} from "../design-system";
import { replaceQuery } from "../routes";
import { AgentConsole } from "./AgentConsole";
import { quietAfterMinutes, sessionNeedsAttention, sessionWord, settingSourceWords, settingWord } from "./vocabulary";

type Session = components["schemas"]["AgentSession"];
type Show = "live" | "attention" | "all";

interface View {
  show: Show;
  role?: string;
  q?: string;
}

function parseView(query: string): View {
  const params = new URLSearchParams(query);
  const show = params.get("show");
  return {
    show: show === "attention" || show === "all" ? show : "live",
    role: params.get("role") || undefined,
    q: params.get("q") || undefined,
  };
}

function writeView(view: View) {
  replaceQuery("agents", { show: view.show === "live" ? undefined : view.show, role: view.role, q: view.q });
}

function SessionState({ session }: { session: Session }) {
  const state = sessionWord(session.state);
  return <Pill tone={state.tone}>{state.word}</Pill>;
}

/** The model and reasoning effort a session runs with, and where each was read. */
function SessionSettings({ session }: { session: Session }) {
  if (!session.model && !session.effort) return <>—</>;
  const source = settingSourceWords(session.modelSource, session.effortSource);
  return <Stack gap={1}>
    <Text as="span">{session.model || "Unknown model"}</Text>
    <Text as="span" variant="small">{session.effort ? `${session.effort} effort` : "Effort unknown"}{source ? ` · ${source}` : ""}</Text>
  </Stack>;
}

function runHref(id: string): string {
  return `#/runs/${encodeURIComponent(id)}`;
}

const emptyWords: Record<Show, string> = {
  live: "No agents running. Agents start when a run or an automation needs them.",
  attention: "No session needs attention.",
  all: "No agent sessions on this rig.",
};

/** Agents: the rig's sessions as a table, filtered to live ones, ones that need a person, or all. */
export function Agents({ query = "" }: { query?: string }) {
  const view = useMemo(() => parseView(query), [query]);
  const sessions = useResource<components["schemas"]["AgentSessionList"]>(
    `/api/v1/agents?state=${view.show === "live" ? "active" : "all"}`, { failure: "Could not read agent sessions.", events: ["run.", "unit."] });
  const fresh = freshnessOf([sessions], "sessions could not be read");
  const agents = sessions.data?.agents;
  const roles = useMemo(() => [...new Set((agents ?? []).map(session => session.role).filter(Boolean))].sort(), [agents]);
  const shown = useMemo(() => {
    const needle = (view.q ?? "").trim().toLowerCase();
    const now = Date.now();
    return (agents ?? []).filter(session => (view.show !== "attention" || sessionNeedsAttention(session.state, session.lastActiveAt, now))
      && (!view.role || session.role === view.role)
      && (!needle || [session.name, session.id, session.runId ?? "", session.title ?? ""].some(value => value.toLowerCase().includes(needle))));
  }, [agents, view]);
  const filtering = Boolean(view.role || view.q);
  const clear = () => writeView({ show: view.show });
  const columns: DataTableColumn<Session>[] = [
    { key: "name", label: "Session", sortable: true, render: session => <Stack gap={1}>
      <Link href={`#/agents/${encodeURIComponent(session.id)}`}>{session.name || session.id}</Link>
      {session.title && <Text as="span" variant="small">{session.title}</Text>}
    </Stack> },
    { key: "role", label: "Role", sortable: true },
    { key: "state", label: "State", sortable: true, sortValue: session => sessionWord(session.state).word, render: session => <SessionState session={session} /> },
    { key: "model", label: "Model · effort", sortable: true, hideBelow: "narrow", sortValue: session => `${session.model ?? ""} ${session.effort ?? ""}`,
      render: session => <SessionSettings session={session} /> },
    { key: "runId", label: "Run · unit", render: session => session.runId
      ? <Stack gap={1}><Link href={runHref(session.runId)}>{session.runId}</Link>{session.unitId && <Text as="span" variant="small">{session.unitId}</Text>}</Stack>
      : "—" },
    { key: "lastActiveAt", label: "Last active", sortable: true, sortValue: session => session.lastActiveAt ? Date.parse(session.lastActiveAt) : 0,
      render: session => session.lastActiveAt ? <Stack gap={1}>
        <Timestamp value={session.lastActiveAt} />
        {sessionNeedsAttention(session.state, session.lastActiveAt) && session.state === "active" && <Pill tone="wait">Quiet</Pill>}
      </Stack> : "—" },
    { key: "rig", label: "Rig", sortable: true, hideBelow: "narrow" },
  ];
  return <Stack gap={5}>
    <PageHeader title="Agents" freshness={fresh ? <Freshness {...fresh} /> : undefined} />
    {sessions.error && !sessions.data && <Banner tone="bad" detail={sessions.error.detail}
      action={<Button size="sm" onClick={sessions.refresh}>Retry</Button>}>{sessions.error.message}</Banner>}
    {(sessions.data || !sessions.error) && <DataTable label="Agent sessions" density="compact" loading={!sessions.data}
      defaultSort={{ key: "name", direction: "ascending" }} rows={shown} columns={columns}
      empty={filtering ? "No sessions match these filters." : emptyWords[view.show]}
      emptyAction={filtering ? <Button size="sm" onClick={clear}>Clear filters</Button> : undefined}
      toolbar={<FilterBar search={{ value: view.q ?? "", onChange: q => writeView({ ...view, q: q || undefined }), placeholder: "Session, run or task", label: "Search sessions" }}
        summary={agents ? `${shown.length} ${shown.length === 1 ? "session" : "sessions"}` : undefined} onClear={filtering ? clear : undefined}>
        <SegmentedControl label="Show" value={view.show} onChange={show => writeView({ ...view, show })}
          options={[{ value: "live", label: "Live" }, { value: "attention", label: "Needs attention" }, { value: "all", label: "All" }]} />
        <Select label="Role" value={view.role ?? ""} onChange={role => writeView({ ...view, role: role || undefined })}
          options={[{ value: "", label: "All roles" }, ...roles.map(role => ({ value: role, label: role }))]} />
      </FilterBar>} />}
    {view.show === "attention" && <Text variant="small">Needs attention: sessions that failed to start, are quarantined, or are running but quiet for more than {quietAfterMinutes} min.</Text>}
  </Stack>;
}

export function AgentSession({ id }: { id: string }) {
  return <SessionDetails key={id} id={id} />;
}

/** One session: its state and actions in the header, then its work and runtime. Read only, apart from opening it on the host and stopping it. */
function SessionDetails({ id }: { id: string }) {
  const toast = useToast();
  const endpoint = `/api/v1/agents/${encodeURIComponent(id)}`;
  const resource = useResource<Session>(endpoint, { failure: "Could not read this agent session." });
  const { data: session, setData: setSession, error, refresh } = resource;
  const fresh = freshnessOf([resource], "the session could not be read");
  const [confirm, setConfirm] = useState(false);
  const [pending, setPending] = useState<"terminal" | "stop">();
  const [stopError, setStopError] = useState<{ message: string; detail?: string }>();
  const active = session?.state === "active";
  // The console stays after the agent finished, with its last screen.
  const [watched, setWatched] = useState(false);
  useEffect(() => { if (active) setWatched(true); }, [active]);
  const name = session?.name || id;

  async function openLocal() {
    setPending("terminal");
    try {
      await request(endpoint + "/terminal", { method: "POST" }, "Could not open the local session.");
      toast.show("ok", `Opened ${name} in the host terminal.`);
    } catch (e) {
      const { message, detail } = problem(e, "Could not open the local session.");
      toast.show("bad", message, { detail });
    } finally {
      setPending(undefined);
    }
  }

  async function stop() {
    setPending("stop");
    setStopError(undefined);
    try {
      const result = await requestJSON<components["schemas"]["AgentStopResult"]>(endpoint + "/stop", { method: "POST" }, "Could not stop the session.");
      if (result.id !== id) throw new Error("The stop result belongs to another session.");
      setSession(current => current && { ...current, state: result.state });
      setConfirm(false);
      toast.show("ok", `Stopped ${name}. Gas City reports it ${sessionWord(result.state).word.toLowerCase()}.`);
      refresh();
    } catch (e) {
      setStopError(problem(e, "Could not stop the session."));
    } finally {
      setPending(undefined);
    }
  }

  const status = session ? <SessionState session={session} /> : undefined;
  return <Stack gap={5}>
    <PageHeader title={name} titleFace="text" back={{ label: "Agents", href: "#/agents" }} status={status}
      meta={session ? <Text as="span" variant="small">{session.role} · {session.rig}</Text> : undefined}
      freshness={fresh ? <Freshness {...fresh} /> : undefined}
      actions={active ? <>
        {isLocalOrigin(window.location.hostname) && <Button loading={pending === "terminal"} disabled={Boolean(pending)} onClick={() => void openLocal()}>Open local session</Button>}
        <Button tone="danger" disabled={Boolean(pending)} onClick={() => { setStopError(undefined); setConfirm(true); }}>Stop session</Button>
      </> : undefined} />
    {error && !session && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={refresh}>Retry</Button>}>{error.message}</Banner>}
    {session && watched && <AgentConsole id={id} name={name} />}
    {session && <Grid min="md">
      <Panel title="Work">
        <KeyValue items={[
          { label: "Task", value: session.title || "No task claimed" },
          { label: "Run", value: session.runId ? <Link href={runHref(session.runId)}>{session.runId}</Link> : "None" },
          ...(session.unitId ? [{ label: "Unit", value: session.unitId, data: true }] : []),
          ...(session.beadId ? [{ label: "Bead", value: session.beadId, data: true }] : []),
          { label: "Last active", value: session.lastActiveAt ? <Timestamp value={session.lastActiveAt} /> : "Not recorded" },
        ]} />
      </Panel>
      <Panel title="Runtime">
        <Stack>
          <KeyValue items={[
            { label: "Session ID", value: session.id, data: true },
            ...(session.sessionName && session.sessionName !== session.name ? [{ label: "Runtime session", value: session.sessionName, data: true }] : []),
            { label: "Template", value: session.template, data: true },
            ...(session.provider ? [{ label: "Provider", value: session.provider }] : []),
            { label: "Model", value: settingWord(session.model, session.modelSource), data: Boolean(session.model) },
            { label: "Effort", value: settingWord(session.effort, session.effortSource), data: Boolean(session.effort) },
            ...(session.createdAt ? [{ label: "Created", value: <Timestamp value={session.createdAt} /> }] : []),
          ]} />
          {(session.modelSource || session.effortSource) && <Text variant="small">
            Recorded values come from the session&apos;s latest recorded response; configured at launch is the command Gas City started it with.
          </Text>}
          {session.workDir && <Mono variant="block" label="Working directory">{session.workDir}</Mono>}
        </Stack>
      </Panel>
    </Grid>}
    {confirm && session && <ConfirmDialog open={active} tone="danger" title="Stop this session?" confirmLabel="Stop session"
      loading={pending === "stop"} onCancel={() => setConfirm(false)} onConfirm={() => void stop()}>
      <Stack>
        <Text>Gas City will suspend {name} and interrupt its current work.</Text>
        {stopError && <Banner tone="bad" focusOnChange detail={stopError.detail}>{stopError.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Stack>;
}
