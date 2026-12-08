import { useMemo, useState } from "react";
import type { components } from "../api/schema";
import { useResource } from "../api/resource";
import { Banner, Button, DataTable, FilterBar, KeyValue, Link, Panel, Select, Stack, Text } from "../design-system";
import { formatCost, formatSeconds, formatTokens } from "./format";
import { useReportFreshness } from "./pageFreshness";

type Report = components["schemas"]["UsageReport"];
type Summary = components["schemas"]["UsageSummary"];

function cost(usage: Summary): string {
  return usage.costMicrousd == null ? (usage.unpriced ? "Unpriced" : formatCost(0)) : formatCost(usage.costMicrousd);
}

/**
 * Guzzoline › Formulas: spend by formula, then one execution's agent attempts
 * with their execution time and handoff wait.
 */
export function FormulaUsage() {
  const [selected, setSelected] = useState("");
  const report = useResource<Report>(`/api/v1/usage/report${selected ? `?run=${encodeURIComponent(selected)}` : ""}`,
    { failure: "Could not read formula usage." });
  useReportFreshness([report], "formula usage could not be read");
  // The overview's executions stay listed while one execution is read.
  const [overview, setOverview] = useState<Report>();
  if (report.data && !selected && report.data !== overview) setOverview(report.data);
  const known = overview ?? report.data;
  const executions = useMemo(() => (known?.formulas ?? []).flatMap(formula => formula.executions.map(execution => ({
    value: execution.runId, label: `${execution.title || execution.runId} · ${formula.formula || "Unknown formula"}`,
  }))), [known?.formulas]);
  const data = report.data;
  const execution = selected && data?.execution?.runId === selected ? data.execution : undefined;
  return <Stack>
    {report.error && !data && <Banner tone="bad" detail={report.error.detail}
      action={<Button size="sm" onClick={report.refresh}>Retry</Button>}>{report.error.message}</Banner>}
    <FilterBar onClear={selected ? () => setSelected("") : undefined}>
      <Select label="Formula execution" options={[{ value: "", label: "All formulas" }, ...executions]} value={selected} onChange={setSelected} />
    </FilterBar>
    {!selected && (data || !report.error) && <DataTable label="Usage by formula" density="compact" loading={!data} columns={[
      { key: "formula", label: "Formula" }, { key: "runs", label: "Runs", numeric: true }, { key: "measured", label: "Measured", numeric: true },
      { key: "tokens", label: "Tokens", numeric: true }, { key: "elapsed", label: "Elapsed", numeric: true },
      { key: "handoff", label: "Handoff wait", numeric: true }, { key: "cost", label: "Cost (USD)", numeric: true },
      { key: "missing", label: "Missing telemetry", numeric: true, hideBelow: "narrow" },
    ]} rows={(data?.formulas ?? []).map(formula => ({
      id: formula.formula || "unknown", formula: formula.formula || "Unknown formula",
      runs: formula.runs, measured: formula.measuredRuns, tokens: formatTokens(formula.usage.tokens), elapsed: formatSeconds(formula.elapsedSeconds),
      handoff: `${formatSeconds(formula.handoffWaitSeconds)} (${formula.unmeasuredHandoffs} unknown)`, cost: cost(formula.usage),
      missing: `${formula.missingTelemetryRuns} runs`,
    }))} empty="No imported formula executions." />}
    {execution && <Panel title="Execution">
      <Stack>
        <KeyValue items={[
          { label: "Run", value: <Link href={`#/runs/${encodeURIComponent(execution.runId)}`}>{execution.runId}</Link>, data: true },
          { label: "Formula", value: execution.formula || "Unknown formula" },
          { label: "Tokens", value: formatTokens(execution.usage.tokens), data: true }, { label: "Cost", value: cost(execution.usage), data: true },
          { label: "Run elapsed", value: formatSeconds(execution.elapsedSeconds), data: true },
          { label: "Execution", value: `${formatSeconds(execution.executionSeconds)} (${execution.unmeasuredExecutions} unknown)`, data: true },
          { label: "Handoff wait", value: `${formatSeconds(execution.handoffWaitSeconds)} (${execution.unmeasuredHandoffs} unknown)`, data: true },
        ]} />
        <DataTable label={`Agent attempts in ${execution.runId}`} density="compact" columns={[
          { key: "attempt", label: "Attempt" }, { key: "session", label: "Agent session" }, { key: "role", label: "Role" }, { key: "model", label: "Model" },
          { key: "unit", label: "Unit" }, { key: "telemetry", label: "Telemetry" }, { key: "tokens", label: "Tokens", numeric: true },
          { key: "handoff", label: "Handoff wait", numeric: true }, { key: "execution", label: "Execution", numeric: true },
          { key: "cost", label: "Cost (USD)", numeric: true },
        ]} rows={execution.agents.map((agent, index) => ({
          id: `${agent.attemptId || "unattributed"}-${agent.model}-${index}`,
          attempt: agent.attemptId || "Unattributed",
          session: agent.sessionId ? <Link href={`#/agents/${encodeURIComponent(agent.sessionId)}`}>{agent.sessionId}</Link> : "Unattributed",
          role: agent.role || "Unknown role", model: agent.model || "Unknown model",
          unit: agent.unitId || "Unattributed", telemetry: agent.telemetryStatus === "missing" ? "Missing" : `${agent.usage.observations} responses`,
          tokens: formatTokens(agent.usage.tokens), handoff: formatSeconds(agent.handoffWaitSeconds), execution: formatSeconds(agent.executionSeconds), cost: cost(agent.usage),
        }))} empty="No claims or measured usage for this execution." />
      </Stack>
    </Panel>}
    {data && data.unattributed.observations > 0 && <Text variant="small">
      Unattributed usage: {data.unattributed.observations} responses, {formatTokens(data.unattributed.tokens)} tokens, {cost(data.unattributed)}.
    </Text>}
    {data && <Text variant="small">{data.handoffMethod}</Text>}
  </Stack>;
}
