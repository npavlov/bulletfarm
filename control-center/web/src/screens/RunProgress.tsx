import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, KeyValue, Link, Loader, LogView, Mono, Panel, Stack } from "../design-system";

import { AbortRun } from "./AbortRun";
import { ReworkRun } from "./ReworkRun";
import { GateActions } from "./GateActions";
import { ManualQA } from "./ManualQA";
import { Stepper } from "../design-system";

type Detail = components["schemas"]["RunDetail"];

export function RunProgress({ run, onRead }: { run: string; onRead?: (summary: Detail["run"]) => void }) {
  const [detail, setDetail] = useState<Detail>();
  const [error, setError] = useState("");
  const [lastRead, setLastRead] = useState<Date>();
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    let active = true;
    let reading = false;
    let controller: AbortController | undefined;
    async function read() {
      if (!active || reading || document.hidden) return;
      reading = true;
      const current = new AbortController();
      controller = current;
      try {
        const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}?progressOnly=true`, { signal: current.signal });
        const data = await response.json();
        if (!response.ok) throw new Error(data.message || "Could not read this run.");
        if (active && !current.signal.aborted) {
          setDetail(data);
          setLastRead(new Date());
          onRead?.(data.run);
          setError("");
        }
      } catch (e) {
        if (active && !current.signal.aborted) setError((e as Error).message);
      } finally {
        if (controller === current) {
          reading = false;
          controller = undefined;
        }
      }
    }
    const onVisible = () => { if (!document.hidden) void read(); };
    void read();
    const timer = window.setInterval(() => void read(), 15_000);
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      active = false;
      controller?.abort();
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [run, revision, onRead]);
  const kind = detail?.run.kind;
  const title = kind === "qa" ? "AI Manual QA progress" : kind === "review" ? "Code Review progress" : kind === "legacy" ? "Legacy run progress" : "Feature progress";
  const next = detail?.nextAction || detail?.run.nextAction;
  const gateGroups = new Map<string, NonNullable<Detail["gates"]>>();
  for (const gate of detail?.gates || []) {
    const unit = gate.unit || "Run verification";
    gateGroups.set(unit, [...(gateGroups.get(unit) || []), gate]);
  }
  return <Stack><Panel title={title} actions={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Refresh progress</Button>}>
    <Stack>
      {error && <Banner tone="bad">
        {detail && lastRead ? `Showing data last read ${lastRead.toLocaleString()}. ` : ""}
        {error}
      </Banner>}
      {!error && !detail && <Loader label="Reading run progress" />}
      {detail && <>
        {!!detail.stages?.length && <Stepper label="Run stages" steps={detail.stages} />}
        <KeyValue items={[
          { label: "Phase", value: detail.phase || detail.run.status },
          ...(next ? [
            { label: "Current step", value: next.currentStep },
            { label: "Next action", value: next.state },
            { label: "Waiting for", value: next.waitingFor },
            { label: "Can advance", value: next.advanceBy },
            ...(next.lastTransition ? [{ label: "Last confirmed transition", value: next.lastTransition + (next.lastTransitionAt ? ` — ${next.lastTransitionAt}` : "") }] : []),
          ] : []),
          ...(detail.flow ? [{ label: "Flow", value: detail.flow }] : []),
          ...(detail.mode ? [{ label: "Dispatch mode", value: detail.mode }] : []),
          ...(kind === "qa" && detail.qa ? [
            { label: "Source feature", value: <Link href={"#/runs/" + encodeURIComponent(detail.qa.sourceRunId)}>{detail.qa.sourceRunId}</Link> },
            { label: "Source revision", value: <Mono>{detail.qa.headSha}</Mono>, data: true },
            ...(detail.qa.automationName ? [{ label: "Automation", value: detail.qa.automationName }] : []),
            ...(detail.qa.changeUrl ? [{ label: "Source change", value: <Link href={detail.qa.changeUrl}>Open pull or merge request</Link> }] : []),
          ] : []),
          ...(kind === "review" && detail.review ? [
            { label: "Target", value: detail.review.changeUrl ? <Link href={detail.review.changeUrl}>{detail.run.source}</Link> : detail.run.source },
            { label: "Reviewed revision", value: <Mono>{detail.review.headSha}</Mono>, data: true },
            { label: "Review order", value: detail.review.orderName },
            ...(detail.review.verdict ? [{ label: "Verdict", value: detail.review.verdict }] : []),
            ...(detail.review.posted != null ? [{ label: "Publication", value: detail.review.posted ? "Posted to the forge" : "Report only" }] : []),
          ] : []),
          { label: "Recorded tokens", value: detail.tokens?.toLocaleString() ?? "Unrecorded", data: true },
          ...(detail.proposalUrl && /^https?:\/\//i.test(detail.proposalUrl) ? [{ label: "Draft", value: <Link href={detail.proposalUrl}>Open pull or merge request</Link> }] : []),
        ]} />
        {kind === "qa" && detail.qa?.summary && <LogView label="QA summary" wrap lines={[detail.qa.summary, detail.qa.blockedReason].filter(Boolean) as string[]} />}
        {kind === "qa" && !!detail.qa?.plan?.length && <DataTable label="Test plan" rows={detail.qa.plan} columns={[
          { key: "id", label: "Scenario" }, { key: "criterion", label: "Criterion" }, { key: "driver", label: "Driver" },
          { key: "action", label: "Action" }, { key: "expected", label: "Expected" },
        ]} />}
        {kind === "qa" && !!detail.qa?.criteria?.length && <DataTable label="Criteria and evidence" rows={detail.qa.criteria.map(item => ({ ...item, id: item.scenario_id }))} columns={[
          { key: "criterion", label: "Criterion" }, { key: "result", label: "Result" },
          { key: "action", label: "Action" }, { key: "evidence", label: "Evidence" },
        ]} />}
        {kind === "review" && !!detail.review?.lanes.length && <KeyValue items={[{ label: "Review lanes", value: detail.review.lanes.join(", ") }]} />}
        {kind === "review" && !!detail.review?.findings.length && <>
          <DataTable label="Verified findings" rows={detail.review.findings.map((item, index) => ({ ...item, id: `${item.path}:${item.line}:${index}`, location: `${item.path || "Summary"}:${item.line || "—"}` }))} columns={[
            { key: "location", label: "Location" }, { key: "severity", label: "Severity" },
            { key: "confidence", label: "Confidence" }, { key: "claim", label: "Finding" },
          ]} />
          {detail.review.findings.map((finding, index) => <LogView key={`${finding.path}:${finding.line}:${index}`} label={finding.claim} wrap maxLines={12}
            lines={["Evidence: " + finding.evidence, "Suggested fix: " + finding.suggestedFix]} />)}
        </>}
        <DataTable label="Run units" rows={detail.units} columns={[
          { key: "title", label: "Unit" },
          ...(detail.units.some(unit => unit.implementationRole) ? [
            { key: "implementationRole", label: "Specialist" },
            { key: "tester", label: "Tester", render: (unit: Detail["units"][number]) => unit.tester == null ? "—" : (unit.tester ? "Assigned" : "Omitted") },
          ] : []),
          { key: "status", label: "Status" },
        ]} empty="No units yet." />
        {[...gateGroups.entries()].map(([unit, gates]) => <Stack key={unit}>
          <KeyValue items={[{ label: "Verification unit", value: unit }]} />
          <DataTable label={`Gate attempts for ${unit}`} columns={[
            { key: "step", label: "Gate" }, { key: "attempt", label: "Attempt", numeric: true },
            { key: "outcome", label: "Result", render: gate => gate.outcome === "error" ? "Could not run" : (gate.outcome || gate.status) },
            { key: "infrastructureRetries", label: "Infrastructure retries", render: gate => gate.infrastructureRetries || 0, numeric: true },
          ]} rows={gates.map(gate => ({ ...gate, id: gate.id + "/" + gate.attempt }))} />
          {gates.filter(g => g.controlId || g.operator).map(gate =>
            <GateActions key={gate.step + "/" + gate.attempt} run={run} gate={gate} onChange={() => setRevision(v => v + 1)} />)}
          {gates.map(gate => (gate.stdout || gate.stderr || gate.outcome === "error") &&
            <LogView key={gate.id + "/" + gate.attempt} label={`${unit} · ${gate.step}, attempt ${gate.attempt}`} wrap maxLines={8}
              lines={[gate.stdout, gate.stderr, gate.outcome === "error" && !gate.stdout && !gate.stderr && "Verification could not run; no output was recorded.", gate.truncated && "[output truncated]"].filter(Boolean).join("\n").trimEnd().split("\n")} />)}
        </Stack>)}
      </>}
    </Stack>
  </Panel>
    {detail?.run.kind === "feature" && detail.run.status === "closed" && detail.proposalUrl &&
      <ReworkRun run={run} full={detail.flow === "full"} onStarted={() => setRevision(v => v + 1)} />}
    {detail?.run.kind === "feature" && detail.run.status === "closed" && detail.proposalUrl && <ManualQA run={run} onRework={() => setRevision(v => v + 1)} />}
    {detail && <AbortRun id={run} enabled={detail.run.status !== "closed"} onAborted={() => setRevision(v => v + 1)} />}
  </Stack>;
}
