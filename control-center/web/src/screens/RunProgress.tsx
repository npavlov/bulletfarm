import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, KeyValue, Link, Loader, LogView, Panel, Stack } from "../design-system";

import { AbortRun } from "./AbortRun";
import { ReworkRun } from "./ReworkRun";
import { GateActions } from "./GateActions";
import { ManualQA } from "./ManualQA";

type Detail = components["schemas"]["RunDetail"];

export function RunProgress({ run, onRead }: { run: string; onRead?: (summary: Detail["run"]) => void }) {
  const [detail, setDetail] = useState<Detail>();
  const [error, setError] = useState("");
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}?progressOnly=true`, { signal: controller.signal });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "Could not read this run.");
      if (!controller.signal.aborted) {
        setDetail(data);
        onRead?.(data.run);
        setError("");
      }
    }
    read().catch((e: Error) => { if (!controller.signal.aborted) setError(e.message); });
    return () => controller.abort();
  }, [run, revision, onRead]);
  return <Stack><Panel title="Feature progress" actions={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Refresh progress</Button>}>
    <Stack>
      {error && <Banner tone="bad">{error}</Banner>}
      {!error && !detail && <Loader label="Reading run progress" />}
      {detail && <>
        <KeyValue items={[
          { label: "Phase", value: detail.phase || detail.run.status },
          ...(detail.flow ? [{ label: "Flow", value: detail.flow }] : []),
          ...(detail.mode ? [{ label: "Dispatch mode", value: detail.mode }] : []),
          { label: "Recorded tokens", value: detail.tokens?.toLocaleString() ?? "Unrecorded", data: true },
          ...(detail.proposalUrl && /^https?:\/\//i.test(detail.proposalUrl) ? [{ label: "Draft", value: <Link href={detail.proposalUrl}>Open pull or merge request</Link> }] : []),
        ]} />
        <DataTable label="Run units" rows={detail.units} columns={[
          { key: "title", label: "Unit" },
          ...(detail.units.some(unit => unit.implementationRole) ? [
            { key: "implementationRole", label: "Specialist" },
            { key: "tester", label: "Tester", render: (unit: Detail["units"][number]) => unit.tester == null ? "—" : (unit.tester ? "Assigned" : "Omitted") },
          ] : []),
          { key: "status", label: "Status" },
        ]} empty="No units yet." />
        {!!detail.gates?.length && <DataTable label="Gate attempts" columns={[
          { key: "step", label: "Gate" }, { key: "unit", label: "Unit" }, { key: "attempt", label: "Attempt", numeric: true },
          { key: "outcome", label: "Result", render: gate => gate.outcome || gate.status },
          { key: "infrastructureRetries", label: "Infrastructure retries", render: gate => gate.infrastructureRetries || 0, numeric: true },
        ]} rows={detail.gates.map(gate => ({ ...gate, id: gate.id + "/" + gate.attempt }))} />}
        {detail.gates?.filter(g => g.controlId || g.operator).map(gate =>
          <GateActions key={gate.step + "/" + gate.unit + "/" + gate.attempt} run={run} gate={gate} onChange={() => setRevision(v => v + 1)} />)}
        {detail.gates?.filter(g => g.stdout || g.stderr).map(gate =>
          <LogView key={gate.id + "/" + gate.attempt} label={`${gate.step}, attempt ${gate.attempt}`} wrap maxLines={8}
            lines={[gate.stdout, gate.stderr, gate.truncated && "[output truncated]"].filter(Boolean).join("\n").trimEnd().split("\n")} />)}
      </>}
    </Stack>
  </Panel>
    {detail?.run.status === "closed" && detail.proposalUrl &&
      <ReworkRun run={run} full={detail.flow === "full"} onStarted={() => setRevision(v => v + 1)} />}
    {detail?.run.status === "closed" && detail.proposalUrl && <ManualQA run={run} onRework={() => setRevision(v => v + 1)} />}
    {detail && <AbortRun id={run} enabled={detail.run.status !== "closed"} onAborted={() => setRevision(v => v + 1)} />}
  </Stack>;
}
