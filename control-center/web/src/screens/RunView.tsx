import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import {
  Banner, Button, EmptyState, Grid, Link, Loader, Mono,
  PageHeader, Panel, Row, RunCard, Stack, Stat, Tabs, type StateTone,
} from "../design-system";
import { NewRun } from "./NewRun";
import { RunChanges } from "./RunChanges";
import { RunDesign } from "./RunDesign";
import { RunEnvironment } from "./RunEnvironment";
import { RunProgress } from "./RunProgress";
import { RunQuestions } from "./RunQuestions";
import { RunTerminal } from "./RunTerminal";

type Run = components["schemas"]["Run"];

export function RunView({ id, view }: { id: string; view: string }) {
  const [summary, setSummary] = useState<Run>();
  const [progressRevision, setProgressRevision] = useState(0);
  const [runs, setRuns] = useState<Run[]>();
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState("");
  const [stale, setStale] = useState(false);
  const [newRunOpen, setNewRunOpen] = useState(false);
  useEffect(() => {
    if (id) return;
    const controller = new AbortController();
    let reading = false;
    async function read() {
      if (reading || controller.signal.aborted) return;
      reading = true;
      try {
        const response = await fetch("/api/v1/runs", { signal: controller.signal });
        if (!response.ok) throw new Error("Could not list active runs.");
        const list: components["schemas"]["RunList"] = await response.json();
        if (!controller.signal.aborted) {
          setRuns(list.runs);
          setError("");
          setStale(false);
        }
      } catch (err) {
        if (!controller.signal.aborted) {
          setError(err instanceof Error ? err.message : "Could not list active runs.");
          setStale(true);
        }
      } finally { reading = false; }
    }
    void read();
    const timer = window.setInterval(() => { if (!document.hidden) void read(); }, 15_000);
    return () => { controller.abort(); window.clearInterval(timer); };
  }, [revision, id]);

  useEffect(() => {
    setSummary(undefined);
    if (!id || view === "progress") return;
    const controller = new AbortController();
    fetch(`/api/v1/runs/${encodeURIComponent(id)}?progressOnly=true`, { signal: controller.signal })
      .then(async response => {
        const data = await response.json();
        if (!response.ok) throw new Error(data.message || "Could not read this run.");
        if (!controller.signal.aborted) { setSummary(data.run); setError(""); }
      })
      .catch((err: Error) => { if (!controller.signal.aborted) setError(err.message); });
    return () => controller.abort();
  }, [id, view, revision]);

  const refresh = () => setRevision(n => n + 1);
  const problem = error && <Banner tone="bad" action={<Button size="sm" onClick={refresh}>Retry</Button>}>{stale && runs ? "Showing stale data from the last successful refresh. " : ""}{error}</Banner>;
  if (id) {
    const base = "/runs/" + encodeURIComponent(id);
    const selected = summary?.id === id ? summary : runs?.find(run => run.id === id);
    const kind = selected?.kind;
    const feature = kind === "feature";
    const hasChanges = feature || kind === "qa";
    return <Stack gap={5}>
      <Row gap={2}><Link href="#/runs">All runs</Link><Mono>{id}</Mono></Row>
      <PageHeader title={selected?.title || id} />
      {problem}
      <Tabs label="Run views" variant="secondary" value={view} panelId={tab => `run-${id}-${tab}-panel`}
        items={[{ id: "progress", label: "Progress" },
          ...(hasChanges ? [{ id: "changes", label: "Changes" }] : []),
          ...(feature ? [{ id: "design", label: "Design" }, { id: "environment", label: "Local build" },
            ...(isLocalOrigin(window.location.hostname) ? [{ id: "terminal", label: "Terminal" }] : [])] : [])]}
        onChange={tab => { window.location.hash = tab === "progress" ? base : base + "/" + tab; }} />
      <div role="tabpanel" id={`run-${id}-${view}-panel`} aria-labelledby={`run-${id}-${view}-panel-tab`}>
        {view === "progress" && feature && <RunQuestions key={id} run={id} changed={selected?.nextAction?.waitingFor}
          onAnswered={() => setProgressRevision(n => n + 1)} />}
        {view === "progress" && <RunProgress key={`${id}-${progressRevision}`} run={id} onRead={setSummary} />}
        {view !== "progress" && !selected && !error && <Loader label="Reading selected run" />}
        {view === "terminal" && feature && <RunTerminal key={id} id={id} />}
        {view === "changes" && hasChanges && <RunChanges key={id} run={id} />}
        {view === "design" && feature && <RunDesign key={id} run={id} />}
        {view === "environment" && feature && <RunEnvironment key={id} run={id} />}
        {view !== "progress" && selected && !feature && !(view === "changes" && hasChanges) && <EmptyState title="View unavailable for this run type">Open Progress for its recorded status and results.</EmptyState>}
      </div>
    </Stack>;
  }

  const kindNames = { feature: "Feature", qa: "AI Manual QA", review: "Code Review", legacy: "Legacy run" } as const;
  const statusTone = (run: Run): StateTone => run.status === "blocked" || run.nextAction?.state === "blocked" ? "bad"
    : run.status === "in_progress" || run.nextAction?.state === "waiting" || run.nextAction?.state === "active" ? "wait" : "idle";
  return <Stack gap={5}>
    <PageHeader title="Runs" actions={<Row>
      <Button tone="primary" icon="plus" onClick={() => setNewRunOpen(true)}>New run</Button>
    </Row>} />
    {problem}
    {!runs && !error && <Loader label="Reading active runs" />}
    {runs && <>
      <Panel><Grid min="sm">
        <Stat label="Active runs" value={runs.length} />
        <Stat label="Tracked units" value={runs.reduce((sum, run) => sum + run.progress.total, 0)} />
        <Stat label="Closed units" value={runs.reduce((sum, run) => sum + run.progress.closed, 0)} />
      </Grid></Panel>
      <Panel title="Current runs" actions={<Button size="sm" onClick={refresh}>Refresh</Button>}>
        {runs.length === 0 ? <EmptyState title="No active runs">Start a feature, AI Manual QA, or Code Review run.</EmptyState>
          : <Stack>{runs.map(run => <RunCard key={run.id} title={run.title || run.id} runId={run.id}
            kind={kindNames[run.kind ?? "legacy"]} source={run.source || "Source not recorded"} progress={run.progress}
            tone={statusTone(run)} status={run.status.replaceAll("_", " ")} nextAction={run.nextAction}
            actions={<Link href={"#/runs/" + encodeURIComponent(run.id)}>Open run</Link>} />)}</Stack>}
      </Panel>
    </>}
    {newRunOpen && <NewRun onClose={() => setNewRunOpen(false)} onStarted={runId => {
      setNewRunOpen(false);
      window.location.hash = "/runs/" + encodeURIComponent(runId);
    }} />}
  </Stack>;
}
