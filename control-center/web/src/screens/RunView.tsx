import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import {
  Banner, Button, DataTable, EmptyState, Grid, Link, Loader, Mono,
  PageHeader, Panel, Pill, Row, Stack, Stat, Tabs,
} from "../design-system";
import { AbortRun } from "./AbortRun";
import { RunDesign } from "./RunDesign";
import { RunEnvironment } from "./RunEnvironment";
import { RunProgress } from "./RunProgress";

type Run = components["schemas"]["Run"];

export function RunView({ id, view }: { id: string; view: string }) {
  const [runs, setRuns] = useState<Run[]>();
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      const response = await fetch("/api/v1/runs", { signal: controller.signal });
      if (!response.ok) throw new Error("Could not list active runs.");
      const list: components["schemas"]["RunList"] = await response.json();
      if (!controller.signal.aborted) {
        setRuns(list.runs);
        setError("");
      }
    }
    read().catch((err: Error) => { if (!controller.signal.aborted) setError(err.message); });
    return () => controller.abort();
  }, [revision, id]);

  const refresh = () => setRevision(n => n + 1);
  const problem = error && <Banner tone="bad" action={<Button size="sm" onClick={refresh}>Retry</Button>}>{error}</Banner>;
  if (id) {
    const base = "/runs/" + encodeURIComponent(id);
    const selected = runs?.find(run => run.id === id);
    return <Stack gap={5}>
      <Row gap={2}><Link href="#/runs">All runs</Link><Mono>{id}</Mono></Row>
      <PageHeader title={selected?.title || id} />
      <Tabs label="Run views" variant="secondary" value={view}
        items={[{ id: "progress", label: "Progress" }, { id: "design", label: "Design" }, { id: "environment", label: "Local build" }]}
        onChange={tab => { window.location.hash = tab === "progress" ? base : base + "/" + tab; }} />
      {problem}
      {view === "progress" && <>
        <RunProgress key={id + "/" + revision} run={id} />
        <AbortRun key={id} id={id} enabled={Boolean(selected)} onAborted={refresh} />
      </>}
      {view === "design" && <RunDesign key={id} run={id} />}
      {view === "environment" && <RunEnvironment key={id} run={id} />}
    </Stack>;
  }

  return <Stack gap={5}>
    <PageHeader title="Runs" actions={<Row>
      {isLocalOrigin(window.location.hostname) && <Link href="#/terminal">Host terminal</Link>}
      <Button tone="primary" icon="plus" onClick={() => { window.location.hash = "/runs/new"; }}>New run</Button>
    </Row>} />
    {problem}
    {!runs && !error && <Loader label="Reading active runs" />}
    {runs && <>
      <Panel><Grid min="sm">
        <Stat label="Active runs" value={runs.length} />
        <Stat label="Tracked units" value={runs.reduce((sum, run) => sum + run.progress.total, 0)} />
        <Stat label="Closed units" value={runs.reduce((sum, run) => sum + run.progress.closed, 0)} />
      </Grid></Panel>
      <Panel title="Active runs" actions={<Button size="sm" onClick={refresh}>Refresh</Button>}>
        {runs.length === 0 ? <EmptyState title="No active runs">Start a run to build a feature from its spec.</EmptyState>
          : <DataTable label="Active runs" rows={runs} columns={[
            { key: "title", label: "Run", sortable: true, render: run => <Link href={"#/runs/" + encodeURIComponent(run.id)}>{run.title || run.id}</Link> },
            { key: "status", label: "Status", sortable: true, render: run => <Pill tone={run.status === "in_progress" ? "wait" : "idle"}>{run.status.replaceAll("_", " ")}</Pill> },
            { key: "progress", label: "Units closed", numeric: true, render: run => run.progress.closed + " / " + run.progress.total },
            { key: "id", label: "Run ID", render: run => <Mono>{run.id}</Mono> },
          ]} />}
      </Panel>
    </>}
  </Stack>;
}
