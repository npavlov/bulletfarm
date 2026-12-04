import { AbortRun } from "./AbortRun";
import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Loader, PageHeader, Select, Stack } from "../design-system";
import { DispatchRun } from "./DispatchRun";
import { RunProgress } from "./RunProgress";
import { RunDesign } from "./RunDesign";
import { RunEnvironment } from "./RunEnvironment";

export function RunView({ id }: { id: string }) {
  const [runs, setRuns] = useState<components["schemas"]["Run"][]>();
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      const response = await fetch("/api/v1/runs", { signal: controller.signal });
      if (!response.ok) throw new Error("Could not list active runs.");
      const list: components["schemas"]["RunList"] = await response.json();
      if (!controller.signal.aborted) setRuns(list.runs);
    }
    read().catch((err: Error) => { if (!controller.signal.aborted) setError(err.message); });
    return () => controller.abort();
  }, [revision]);
  const selected = id || runs?.[0]?.id;
  return <Stack>
    <PageHeader title="Runs" />
    <DispatchRun onStarted={runId => {
      setRevision(v => v + 1);
      window.location.hash = "/runs/" + encodeURIComponent(runId);
    }} />
    {error && <Banner tone="bad">{error}</Banner>}
    {!runs && !error && <Loader label="Reading active runs" />}
    {runs && runs.length > 0 && <Select label="Run" value={selected || ""}
      options={runs.map(run => ({ value: run.id, label: run.title || run.id }))}
      onChange={value => { window.location.hash = "/runs/" + encodeURIComponent(value); }} />}
    {!selected && runs?.length === 0 && <Banner tone="idle">No active runs.</Banner>}
    {selected && <RunProgress key={"progress-" + selected + "/" + revision} run={selected} />}
    {selected && <AbortRun key={"abort-" + selected} id={selected} enabled={runs?.some(run => run.id === selected) ?? false}
      onAborted={() => { window.location.hash = "/runs/" + encodeURIComponent(selected); setRevision(v => v + 1); }} />}
    {selected && <RunDesign key={"design-" + selected} run={selected} />}
    {selected && <RunEnvironment key={selected} run={selected} />}
  </Stack>;
}
