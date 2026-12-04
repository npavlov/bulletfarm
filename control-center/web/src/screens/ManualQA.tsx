import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, KeyValue, Loader, Panel, Stack } from "../design-system";

type Report = components["schemas"]["ManualQAReport"];
type History = components["schemas"]["ManualQAHistory"];

export function ManualQA({ run }: { run: string }) {
  const endpoint = "/api/v1/runs/" + encodeURIComponent(run) + "/qa";
  const [reports, setReports] = useState<Report[]>();
  const [error, setError] = useState("");
  const [starting, setStarting] = useState(false);
  const [revision, setRevision] = useState(0);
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
  const active = reports?.some(r => r.state === "running" || r.state === "preparing");
  return <Panel title="Manual QA" actions={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Refresh QA</Button>}>
    <Stack>
      {error && <Banner tone="bad">{error}</Banner>}
      {!reports && !error && <Loader label="Reading QA reports" />}
      <Button disabled={!reports || active || starting} onClick={start}>{starting ? "Starting QA…" : "Start Manual QA"}</Button>
      {reports?.map(report => <Stack key={report.qaRunId}>
        <KeyValue items={[
          { label: "QA run", value: report.qaRunId, data: true }, { label: "State", value: report.state },
          { label: "Tested revision", value: report.headSha, data: true },
          ...(report.summary ? [{ label: "Summary", value: report.summary }] : []),
        ]} />
        {report.blockedReason && <Banner tone="bad">{report.blockedReason}</Banner>}
        {!!report.criteria?.length && <DataTable label="QA acceptance results" rows={report.criteria.map(c => ({ ...c, id: c.criterion }))}
          columns={[{ key: "criterion", label: "Criterion" }, { key: "result", label: "Result" },
            { key: "action", label: "Action taken" }, { key: "evidence", label: "Observation" }]} />}
      </Stack>)}
    </Stack>
  </Panel>;
}
