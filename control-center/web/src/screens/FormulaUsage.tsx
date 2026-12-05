import { useEffect, useMemo, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, KeyValue, Link, Loader, Panel, Select, Stack } from "../design-system";

type Report = components["schemas"]["UsageReport"];
type Summary = components["schemas"]["UsageSummary"];
const money = new Intl.NumberFormat(undefined, {style:"currency", currency:"USD", maximumFractionDigits:6});

function cost(usage: Summary) {
  return usage.costMicrousd == null ? (usage.unpriced ? "Unpriced" : money.format(0)) : money.format(usage.costMicrousd / 1_000_000);
}
function seconds(value: number | null) {
  return value == null ? "Unknown" : `${value.toLocaleString()} s`;
}

export function FormulaUsage() {
  const [report,setReport] = useState<Report>();
  const [selected,setSelected] = useState("");
  const [error,setError] = useState("");
  const [reload,setReload] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    setError("");
    async function load() {
      const params = new URLSearchParams();
      if (selected) params.set("run",selected);
      const response = await fetch(`/api/v1/usage/report${params.size ? `?${params}` : ""}`,{signal:controller.signal});
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || "Could not read formula usage.");
      if (!controller.signal.aborted) setReport(body);
    }
    load().catch((err: Error) => {if (!controller.signal.aborted) setError(err.message);});
    return () => controller.abort();
  },[selected,reload]);
  const executions = useMemo(() => (report?.formulas ?? []).flatMap(formula => formula.executions.map(execution => ({
    value:execution.runId, label:`${execution.runId} — ${execution.title || execution.runId} (${formula.formula || "Unknown formula"})`,
  }))),[report?.formulas]);
  const execution = selected && report?.execution?.runId === selected ? report.execution : undefined;
  return <Panel title="Formula usage" actions={<Button size="sm" onClick={()=>setReload(n=>n+1)}>Refresh formulas</Button>}><Stack>
    {error && <Banner tone="bad">{error}</Banner>}
    {report ? <>
      <Select label="Formula execution" options={executions} value={selected} placeholder="Choose an execution" onChange={setSelected} />
      {selected && <Button size="sm" onClick={()=>setSelected("")}>Back to formula overview</Button>}
      {!selected && <DataTable label="Usage by formula" columns={[
        {key:"formula",label:"Formula"},{key:"runs",label:"Runs",numeric:true},{key:"measured",label:"Measured",numeric:true},
        {key:"tokens",label:"Tokens",numeric:true},{key:"elapsed",label:"Elapsed",numeric:true},
        {key:"handoff",label:"Handoff wait",numeric:true},{key:"cost",label:"Cost (USD)",numeric:true},
        {key:"missing",label:"Missing telemetry",numeric:true},
      ]} rows={report.formulas.map(formula=>({id:formula.formula || "unknown",formula:formula.formula || "Unknown formula",
        runs:formula.runs,measured:formula.measuredRuns,tokens:formula.usage.tokens.toLocaleString(),elapsed:seconds(formula.elapsedSeconds),
        handoff:`${formula.handoffWaitSeconds.toLocaleString()} s (${formula.unmeasuredHandoffs} unknown)`,cost:cost(formula.usage),
        missing:`${formula.missingTelemetryRuns} runs`}))} empty="No imported formula executions." />}
      {execution && <Stack>
        <KeyValue items={[
          {label:"Run",value:<Link href={`#/runs/${encodeURIComponent(execution.runId)}`}>{execution.runId}</Link>,data:true},{label:"Formula",value:execution.formula || "Unknown formula"},
          {label:"Tokens",value:execution.usage.tokens.toLocaleString(),data:true},{label:"Cost",value:cost(execution.usage),data:true},
          {label:"Run elapsed",value:seconds(execution.elapsedSeconds),data:true},
          {label:"Execution",value:`${execution.executionSeconds.toLocaleString()} s (${execution.unmeasuredExecutions} unknown)`,data:true},
          {label:"Handoff wait",value:`${execution.handoffWaitSeconds.toLocaleString()} s (${execution.unmeasuredHandoffs} unknown)`,data:true},
        ]} />
        <DataTable label={`Agent attempts in ${execution.runId}`} columns={[
          {key:"attempt",label:"Attempt"},{key:"session",label:"Agent session"},{key:"role",label:"Role"},{key:"model",label:"Model"},{key:"unit",label:"Unit"},
          {key:"telemetry",label:"Telemetry"},{key:"tokens",label:"Tokens",numeric:true},
          {key:"handoff",label:"Handoff wait",numeric:true},{key:"execution",label:"Execution",numeric:true},
          {key:"cost",label:"Cost (USD)",numeric:true},
        ]} rows={execution.agents.map((agent,index)=>({id:`${agent.attemptId || "unattributed"}-${agent.model}-${index}`,
          attempt:agent.attemptId || "Unattributed",
          session:agent.sessionId ? <Link href={`#/agents/${encodeURIComponent(agent.sessionId)}`}>{agent.sessionId}</Link> : "Unattributed",
          role:agent.role || "Unknown role",model:agent.model || "Unknown model",
          unit:agent.unitId || "Unattributed",telemetry:agent.telemetryStatus === "missing" ? "Missing" : `${agent.usage.observations} responses`,
          tokens:agent.usage.tokens.toLocaleString(),handoff:seconds(agent.handoffWaitSeconds),execution:seconds(agent.executionSeconds),cost:cost(agent.usage)}))}
          empty="No claims or measured usage for this execution." />
      </Stack>}
      {report.unattributed.observations > 0 && <Banner tone="idle">Unattributed usage: {report.unattributed.observations} responses, {report.unattributed.tokens.toLocaleString()} tokens, {cost(report.unattributed)}.</Banner>}
      <Banner tone="idle">{report.handoffMethod}</Banner>
    </> : !error && <Loader label="Reading formula usage" />}
  </Stack></Panel>;
}
