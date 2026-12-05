import { AbortRun } from "./AbortRun";
import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, KeyValue, Link, Loader, Panel, Stack } from "../design-system";

type Report = components["schemas"]["ManualQAReport"];
type History = components["schemas"]["ManualQAHistory"];

export function ManualQA({ run, onRework }: { run: string; onRework?(): void }) {
  const endpoint = "/api/v1/runs/" + encodeURIComponent(run) + "/qa";
  const [reports, setReports] = useState<Report[]>();
  const [error, setError] = useState("");
  const [starting, setStarting] = useState(false);
  const [revision, setRevision] = useState(0);
  const [reworking, setReworking] = useState("");
  const [reworked, setReworked] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      const response = await fetch(endpoint, { signal: controller.signal });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "Could not read QA results.");
      if (!controller.signal.aborted) {
        setReports((data as History).reports);
        setError("");
      }
    }
    read().catch((e: Error) => { if (!controller.signal.aborted) setError(e.message); });
    return () => controller.abort();
  }, [endpoint, revision]);

  async function start() {
    setStarting(true);
    setError("");
    try {
      const response = await fetch(endpoint, { method: "POST" });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "Could not start Manual QA.");
      setRevision(v => v + 1);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setStarting(false);
    }
  }
  async function rework(report: Report) {
    const failed = report.criteria?.filter(c => c.result === "fail") ?? [];
    if (!failed.length) return;
    setReworking(report.qaRunId);
    setError("");
    try {
      const note = [
        `Manual QA ${report.qaRunId} found failed criteria at ${report.headSha}.`,
        ...failed.map(c => `- ${c.criterion}\n  Action: ${c.action}\n  Observation: ${c.evidence}`),
      ].join("\n");
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/rework`, {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ note }),
      });
      if (!response.ok) {
        const problem = await response.json();
        throw new Error(problem.message || "Could not send failed criteria to rework.");
      }
      setReworked(report.qaRunId);
      onRework?.();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setReworking("");
    }
  }
  const active = reports?.some(r => r.state === "running" || r.state === "preparing");
  return <Panel title="Manual QA" actions={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Refresh QA</Button>}>
    <Stack>
      {error && <Banner tone="bad">{error}</Banner>}
      {!reports && !error && <Loader label="Reading QA reports" />}
      <Button disabled={!reports || active || starting} onClick={start}>{starting ? "Starting QA…" : "Start Manual QA"}</Button>
      {reports?.map(report => <Stack key={report.qaRunId}>
        <KeyValue items={[
          { label: "QA run", value: <Link href={"#/runs/" + encodeURIComponent(report.qaRunId)}>{report.qaRunId}</Link>, data: true }, { label: "State", value: report.state },
          { label: "Tested revision", value: report.headSha, data: true },
          ...(report.automationName ? [{ label: "Automation", value: report.automationName }] : []),
          ...(report.changeUrl ? [{ label: "Source change", value: <Link href={report.changeUrl}>Open pull or merge request</Link> }] : []),
          ...(report.summary ? [{ label: "Summary", value: report.summary }] : []),
        ]} />
        {!!report.plan?.length && <DataTable label="QA test plan" rows={report.plan} columns={[
          { key: "id", label: "Scenario" }, { key: "criterion", label: "Criterion" }, { key: "driver", label: "Driver" },
          { key: "action", label: "Planned action" }, { key: "expected", label: "Expected" },
        ]} />}
        <AbortRun id={report.qaRunId} enabled={report.state === "preparing" || report.state === "running"} onAborted={() => setRevision(v => v + 1)} />
        {report.blockedReason && <Banner tone="bad">{report.blockedReason}</Banner>}
        {!!report.criteria?.length && <DataTable label="QA acceptance results" rows={report.criteria.map(c => ({ ...c, id: c.scenario_id,
          driver: report.plan?.find(scenario => scenario.id === c.scenario_id)?.driver ?? "unrecorded" }))}
          columns={[{ key: "criterion", label: "Criterion" }, { key: "driver", label: "Driver" }, { key: "result", label: "Result" },
            { key: "action", label: "Action taken" }, { key: "evidence", label: "Observation" }]} />}
        {report.criteria?.some(c => c.result === "fail") &&
          <Button disabled={!!reworking || reworked === report.qaRunId} onClick={() => rework(report)}>
            {reworked === report.qaRunId ? "Rework requested" : "Send failed criteria to rework"}
          </Button>}
      </Stack>)}
    </Stack>
  </Panel>;
}
