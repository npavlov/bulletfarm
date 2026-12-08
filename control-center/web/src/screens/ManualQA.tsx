import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, DataTable, EmptyState, KeyValue, Link, Loader, Mono, Panel, Pill, Stack, Text, useToast,
} from "../design-system";
import { postJson, runPath, runRequest } from "./runApi";
import { criterionWords, humanize, qaStateWords, shortSha } from "./runWords";

type Report = components["schemas"]["ManualQAReport"];
type History = components["schemas"]["ManualQAHistory"];
type Criterion = NonNullable<Report["criteria"]>[number];

function stateOf(report: Report) {
  return qaStateWords[report.state] ?? { word: humanize(report.state), tone: "idle" as const };
}

/** The rework note for a report's failed criteria. */
function failedCriteriaNote(report: Report): string {
  const failed = report.criteria?.filter(c => c.result === "fail") ?? [];
  return [
    `Manual QA ${report.qaRunId} found failed criteria at ${report.headSha}.`,
    ...failed.map(c => `- ${c.criterion}\n  Action: ${c.action}\n  Observation: ${c.evidence}`),
  ].join("\n");
}

/** Confirms and starts AI Manual QA of a finished feature. Opened from the run's header and the QA tab. */
export function StartManualQADialog({ run, title = run, onClose, onStarted }: { run: string; title?: string; onClose(): void; onStarted?(report: Report): void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  // A start that recorded its QA run but could not start it names the run:
  // retrying reuses it, aborting discards it.
  const leftBehind = error?.runId;
  async function start() {
    setBusy(true);
    setError(undefined);
    try {
      const report = await runRequest<Report>(runPath(run, "qa"), { method: "POST" });
      toast.show("ok", `AI Manual QA of ${title} started${report?.qaRunId ? ` as run ${report.qaRunId}` : ""}.`);
      onStarted?.(report);
      onClose();
    } catch (e) {
      setError(problem(e, "The Manual QA request failed."));
    } finally {
      setBusy(false);
    }
  }
  async function abort() {
    if (!leftBehind) return;
    setBusy(true);
    try {
      await runRequest(runPath(leftBehind, "abort"), { method: "POST" });
      toast.show("ok", `Manual QA run ${leftBehind} was aborted. Nothing else was started.`);
      onClose();
    } catch (e) {
      setError({ ...problem(e, `Could not abort run ${leftBehind}.`), runId: leftBehind });
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open title="Start AI Manual QA?" confirmLabel={leftBehind ? "Retry QA" : "Start QA"} loading={busy}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void start()}>
    <Stack>
      <Text>Start AI Manual QA of {title}? A QA agent builds the published revision in an isolated environment and exercises it against the spec's acceptance criteria.</Text>
      <Text variant="muted">This spends tokens. The result is a QA report on this run.</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}
        action={leftBehind ? <Button size="sm" tone="danger" disabled={busy} onClick={() => void abort()}>Abort run</Button> : undefined}>
        {error.message}{leftBehind ? " Retry reuses it; abort discards it." : ""}
      </Banner>}
    </Stack>
  </ConfirmDialog>;
}

/** Sends a QA report's failed criteria to the source feature's rework. Confirms with the generated note. */
export function QAReworkDialog({ report, title, onClose, onDone }: { report: Report; title: string; onClose(): void; onDone?(): void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  const note = failedCriteriaNote(report);
  async function send() {
    setBusy(true);
    setError(undefined);
    try {
      await runRequest(runPath(report.sourceRunId, "rework"), postJson({ note }));
      toast.show("ok", `Failed criteria sent to rework for ${title}.`);
      onDone?.();
      onClose();
    } catch (e) {
      setError(problem(e, "The Manual QA request failed."));
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open title="Send to rework?" confirmLabel="Send to rework" loading={busy}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void send()}>
    <Stack>
      <Text>{title} returns to implementation with this note. Rework spends tokens.</Text>
      <Mono variant="block" label="Rework note">{note}</Mono>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}

function counts(report: Report): string {
  const criteria = report.criteria ?? [];
  if (!criteria.length) return report.state === "done" ? "No criteria recorded" : "Not yet";
  const passed = criteria.filter(c => c.result === "pass").length;
  const failed = criteria.filter(c => c.result === "fail").length;
  return `${passed} passed · ${failed} failed`;
}

/** One report's plan and evidence, failed criteria first. Shared by the QA tab and a QA run's Results tab. */
export function QAReportDetail({ report }: { report: Report }) {
  const order = (c: Criterion) => c.result === "fail" ? 0 : c.result === "untested" ? 1 : 2;
  const criteria = [...(report.criteria ?? [])].sort((a, b) => order(a) - order(b));
  return <Stack>
    {report.blockedReason && <Banner tone="bad">{report.blockedReason}</Banner>}
    {report.summary && <Text>{report.summary}</Text>}
    {!!report.plan?.length && <DataTable label="QA test plan" rows={report.plan} columns={[
      { key: "id", label: "Scenario" }, { key: "criterion", label: "Criterion" },
      { key: "driver", label: "Driver", render: s => s.driver === "http" ? "HTTP" : "Browser" },
      { key: "action", label: "Planned action" }, { key: "expected", label: "Expected" },
    ]} />}
    {!!criteria.length && <DataTable label="QA acceptance results" rows={criteria.map(c => ({ ...c, id: c.scenario_id,
      driver: report.plan?.find(scenario => scenario.id === c.scenario_id)?.driver ?? "unrecorded" }))}
      columns={[
        { key: "result", label: "Result", render: c => { const w = criterionWords[c.result] ?? { word: humanize(c.result), tone: "idle" as const }; return <Pill tone={w.tone}>{w.word}</Pill>; } },
        { key: "criterion", label: "Criterion" }, { key: "driver", label: "Driver" },
        { key: "action", label: "Action taken" }, { key: "evidence", label: "Observation" },
      ]} />}
  </Stack>;
}

/** AI Manual QA of a finished feature: its reports, start and send failures to rework. The QA tab. */
export function ManualQA({ run, title = run, onRework }: { run: string; title?: string; onRework?(): void }) {
  const [reports, setReports] = useState<Report[]>();
  const [error, setError] = useState<Problem>();
  const [starting, setStarting] = useState(false);
  const [reworking, setReworking] = useState<Report>();
  const [selectedId, setSelectedId] = useState("");
  const [revision, setRevision] = useState(0);
  const active = reports?.some(r => r.state === "running" || r.state === "preparing");

  useEffect(() => {
    const controller = new AbortController();
    runRequest<History>(runPath(run, "qa"), { signal: controller.signal })
      .then(data => { if (!controller.signal.aborted) { setReports(data.reports); setError(undefined); } })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") setError(problem(e, "Could not read the QA reports.")); });
    return () => controller.abort();
  }, [run, revision]);

  // While a QA run is in motion, follow it.
  useEffect(() => {
    if (!active) return;
    const timer = window.setInterval(() => { if (!document.hidden) setRevision(v => v + 1); }, 15_000);
    return () => window.clearInterval(timer);
  }, [active]);

  const selected = reports?.find(r => r.qaRunId === selectedId) ?? reports?.[0];
  const failed = selected?.criteria?.some(c => c.result === "fail");
  return <Panel title="AI Manual QA" actions={<Button size="sm" disabled={!reports || active} onClick={() => setStarting(true)}>Start AI Manual QA…</Button>}>
    <Stack>
      {error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Retry</Button>}>{error.message}</Banner>}
      {!reports && !error && <Loader label="Reading QA reports" />}
      {reports && reports.length === 0 && <EmptyState title="No QA reports" headingLevel={3}>
        Start AI Manual QA to have an agent exercise the published draft against the spec's acceptance criteria.
      </EmptyState>}
      {reports && reports.length > 0 && <DataTable label="QA reports" density="compact" rows={reports.map(r => ({ ...r, id: r.qaRunId }))} columns={[
        { key: "qaRunId", label: "QA run", render: r => <Link href={"#/runs/" + encodeURIComponent(r.qaRunId)}>{r.qaRunId}</Link> },
        { key: "state", label: "State", render: r => { const s = stateOf(r); return <Pill tone={s.tone}>{s.word}</Pill>; } },
        { key: "headSha", label: "Tested revision", render: r => <Mono>{shortSha(r.headSha)}</Mono> },
        { key: "results", label: "Results", render: r => counts(r) },
        { key: "automationName", label: "Started by", render: r => r.automationName ?? "Operator" },
        { key: "show", label: "Details", render: r => r.qaRunId === selected?.qaRunId ? "Shown below"
          : <Button size="sm" tone="ghost" onClick={() => setSelectedId(r.qaRunId)}>Show</Button> },
      ]} />}
      {selected && <>
        <KeyValue items={[
          { label: "Report", value: selected.qaRunId, data: true },
          ...(selected.automationName ? [{ label: "Automation", value: selected.automationName }] : []),
          ...(selected.changeUrl ? [{ label: "Source change", value: <Link href={selected.changeUrl}>Open pull or merge request</Link> }] : []),
        ]} />
        <QAReportDetail report={selected} />
        {failed && <Button onClick={() => setReworking(selected)}>Send failed criteria to rework…</Button>}
      </>}
    </Stack>
    {starting && <StartManualQADialog run={run} title={title} onClose={() => setStarting(false)} onStarted={() => setRevision(v => v + 1)} />}
    {reworking && <QAReworkDialog report={reworking} title={title} onClose={() => setReworking(undefined)} onDone={onRework} />}
  </Panel>;
}
