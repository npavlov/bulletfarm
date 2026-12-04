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

import { RunTerminal } from "./RunTerminal";

type Run = components["schemas"]["Run"];

export function RunView({ id, view }: { id: string; view: string }) {
  const [runs, setRuns] = useState<Run[]>();
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      const response = await fetch(id ? "/api/v1/runs" : "/api/v1/runs?featuresOnly=true", { signal: controller.signal });
      if (!response.ok) throw new Error("Could not list active features.");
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
    const base = "/features/" + encodeURIComponent(id);
    const selected = runs?.find(run => run.id === id);
    return <Stack gap={5}>
      <Row gap={2}><Link href="#/features">All features</Link><Mono>{id}</Mono></Row>
      <PageHeader title={selected?.title || id} />
      <Tabs label="Feature views" variant="secondary" value={view}
        items={[{ id: "progress", label: "Progress" }, { id: "design", label: "Design" }, { id: "environment", label: "Local build" },
          ...(isLocalOrigin(window.location.hostname) ? [{ id: "terminal", label: "Terminal" }] : [])]}
        onChange={tab => { window.location.hash = tab === "progress" ? base : base + "/" + tab; }} />
      {problem}
      {view === "progress" && <>
        <RunProgress key={id + "/" + revision} run={id} />
        <AbortRun key={id} id={id} enabled={Boolean(selected)} onAborted={refresh} />
      </>}
      {view === "terminal" && <RunTerminal key={id} id={id} />}
      {view === "design" && <RunDesign key={id} run={id} />}
      {view === "environment" && <RunEnvironment key={id} run={id} />}
    </Stack>;
  }

  return <Stack gap={5}>
    <PageHeader title="Features" actions={<Row>
      <Button tone="primary" icon="plus" onClick={() => { window.location.hash = "/features/new"; }}>New feature</Button>
    </Row>} />
    {problem}
    {!runs && !error && <Loader label="Reading active features" />}
    {runs && <>
      <Panel><Grid min="sm">
        <Stat label="Active features" value={runs.length} />
        <Stat label="Tracked units" value={runs.reduce((sum, run) => sum + run.progress.total, 0)} />
        <Stat label="Closed units" value={runs.reduce((sum, run) => sum + run.progress.closed, 0)} />
      </Grid></Panel>
      <Panel title="Active features" actions={<Button size="sm" onClick={refresh}>Refresh</Button>}>
        {runs.length === 0 ? <EmptyState title="No active features">Start a feature from its specification.</EmptyState>
          : <DataTable label="Active features" rows={runs} columns={[
            { key: "title", label: "Feature", sortable: true, render: run => <Link href={"#/features/" + encodeURIComponent(run.id)}>{run.title || run.id}</Link> },
            { key: "status", label: "Status", sortable: true, render: run => <Pill tone={run.status === "in_progress" ? "wait" : "idle"}>{run.status.replaceAll("_", " ")}</Pill> },
            { key: "progress", label: "Units closed", numeric: true, render: run => run.progress.closed + " / " + run.progress.total },
            { key: "id", label: "Feature ID", render: run => <Mono>{run.id}</Mono> },
          ]} />}
      </Panel>
    </>}
  </Stack>;
}
