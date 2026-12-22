import { useMemo, useState } from "react";
import type { components } from "../api/schema";
import { useResource } from "../api/resource";
import { Banner, Button, DataTable, FilterBar, KeyValue, Link, Panel, Select, Stack, Text } from "../design-system";
import { formatCost, formatSeconds, formatTokens, overheadLabel, plural } from "./format";
import { executionWord, formulaWord } from "./formulaWords";
import { useReportFreshness } from "./pageFreshness";
import { RunTime } from "./RunTime";

type Report = components["schemas"]["UsageReport"];
type Summary = components["schemas"]["UsageSummary"];

function cost(usage: Summary): string {
  return usage.costMicrousd == null ? (usage.unpriced ? "Unpriced" : formatCost(0)) : formatCost(usage.costMicrousd);
}

/** "42 s", "42 s · 3 not measured", or "3 not measured" when none was. */
function measured(seconds: number, unmeasured: number, noun: string): string {
  if (unmeasured === 0) return formatSeconds(seconds);
  const missing = `${plural(unmeasured, noun)} not measured`;
  return seconds > 0 ? `${formatSeconds(seconds)} · ${missing}` : missing;
}

/**
 * Guzzoline › Formulas: spend by formula, then one execution's agent attempts
 * with their execution time, and where the time of a finished run went.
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
  // A run that ran several formulas (design, review, crews, integration) is one choice listing them all.
  const executions = useMemo(() => {
    const runs = new Map<string, { title: string; formulas: string[] }>();
    for (const formula of known?.formulas ?? []) {
      for (const execution of formula.executions) {
        const run = runs.get(execution.runId) ?? { title: execution.title, formulas: [] };
        run.formulas.push(formulaWord(formula.formula));
        runs.set(execution.runId, run);
      }
    }
    // Two runs of the same spec share a title: their run ids tell them apart.
    const words = [...runs].map(([runId, run]) => executionWord(run.title, runId));
    return [...runs].map(([runId, run], i) => {
      const word = words[i] ?? runId;
      const shared = word !== runId && words.filter(other => other === word).length > 1;
      return { value: runId, label: `${word}${shared ? ` (${runId})` : ""} · ${run.formulas.join(", ")}` };
    });
  }, [known?.formulas]);
  const data = report.data;
  const execution = selected && data?.execution?.runId === selected ? data.execution : undefined;
  const executionFormulas = execution
    ? execution.formula ? formulaWord(execution.formula) : [...new Set(execution.agents.map(agent => formulaWord(agent.formula)))].join(", ")
    : "";
  return <Stack>
    {report.error && !data && <Banner tone="bad" detail={report.error.detail}
      action={<Button size="sm" onClick={report.refresh}>Retry</Button>}>{report.error.message}</Banner>}
    <FilterBar onClear={selected ? () => setSelected("") : undefined}>
      <Select label="Formula execution" options={[{ value: "", label: "All formulas" }, ...executions]} value={selected} onChange={setSelected} />
    </FilterBar>
    {!selected && (data || !report.error) && <DataTable label="Usage by formula" density="compact" loading={!data} columns={[
      { key: "formula", label: "Formula" }, { key: "runs", label: "Runs", numeric: true }, { key: "measured", label: "Measured", numeric: true },
      { key: "tokens", label: "New tokens", numeric: true }, { key: "cacheRead", label: "Cache reads", numeric: true }, { key: "elapsed", label: "Elapsed", numeric: true },
      { key: "handoff", label: "First response", numeric: true, hideBelow: "narrow" }, { key: "cost", label: "Cost (USD)", numeric: true },
      { key: "missing", label: "Missing telemetry", numeric: true, hideBelow: "narrow" },
    ]} rows={(data?.formulas ?? []).map(formula => ({
      id: formula.formula || "unknown", formula: formulaWord(formula.formula),
      runs: formula.runs, measured: formula.measuredRuns, tokens: formatTokens(formula.usage.tokens - formula.usage.cacheRead), cacheRead: formatTokens(formula.usage.cacheRead), elapsed: formatSeconds(formula.elapsedSeconds),
      handoff: measured(formula.handoffWaitSeconds, formula.unmeasuredHandoffs, "attempt"), cost: cost(formula.usage),
      missing: plural(formula.missingTelemetryRuns, "run"),
    }))} empty="No imported formula executions." />}
    {execution && <Panel title="Execution">
      <Stack>
        <KeyValue items={[
          { label: "Run", value: <Link href={`#/runs/${encodeURIComponent(execution.runId)}`}>{execution.runId}</Link>, data: true },
          { label: "Formula", value: executionFormulas || formulaWord("") },
          { label: "New tokens", value: formatTokens(execution.usage.tokens - execution.usage.cacheRead), data: true },
          { label: "Cache reads", value: formatTokens(execution.usage.cacheRead), data: true }, { label: "Cost", value: cost(execution.usage), data: true },
          { label: "Run elapsed", value: formatSeconds(execution.elapsedSeconds), data: true },
          { label: "First response to close", value: measured(execution.executionSeconds, execution.unmeasuredExecutions, "attempt"), data: true },
          { label: "Claim to first response", value: measured(execution.handoffWaitSeconds, execution.unmeasuredHandoffs, "attempt"), data: true },
        ]} />
        <DataTable label={`Agent attempts in ${execution.runId}`} density="compact" columns={[
          { key: "attempt", label: "Attempt" }, { key: "session", label: "Agent session" }, { key: "formula", label: "Formula", hideBelow: "narrow" },
          { key: "role", label: "Role" }, { key: "model", label: "Model" }, { key: "effort", label: "Effort" },
          { key: "unit", label: "Unit" }, { key: "telemetry", label: "Telemetry" }, { key: "tokens", label: "New tokens", numeric: true },
          { key: "cacheRead", label: "Cache reads", numeric: true }, { key: "handoff", label: "First response", numeric: true }, { key: "execution", label: "Execution", numeric: true },
          { key: "cost", label: "Cost (USD)", numeric: true },
        ]} rows={execution.agents.map((agent, index) => ({
          id: `${agent.attemptId || "unattributed"}-${agent.sessionOverhead ? "overhead" : "claim"}-${agent.model}-${agent.effort}-${index}`,
          attempt: overheadLabel(agent.attemptId || "Unattributed", agent.sessionOverhead),
          session: agent.sessionId ? <Link href={`#/agents/${encodeURIComponent(agent.sessionId)}`}>{agent.sessionId}</Link> : "Unattributed",
          formula: formulaWord(agent.formula), role: agent.role || "Unknown role", model: agent.model || "Unknown model",
          effort: agent.effort || (agent.telemetryStatus === "missing" ? "—" : "Not recorded"),
          unit: agent.unitId || "Unattributed", telemetry: agent.telemetryStatus === "missing" ? "Missing" : plural(agent.usage.observations, "response"),
          tokens: formatTokens(agent.usage.tokens - agent.usage.cacheRead), cacheRead: formatTokens(agent.usage.cacheRead), handoff: formatSeconds(agent.handoffWaitSeconds), execution: formatSeconds(agent.executionSeconds), cost: cost(agent.usage),
        }))} empty="No claims or measured usage for this execution." />
      </Stack>
    </Panel>}
    {execution && <RunTime run={execution.runId} timing={execution.timing} reason={execution.timingReason} />}
    {data && data.cityAgents.observations > 0 && <Text variant="small">
      City agents, which work for no run (gc's own maintenance, for example): {plural(data.cityAgents.observations, "response")}, {formatTokens(data.cityAgents.tokens)} tokens, {cost(data.cityAgents)}.
    </Text>}
    {data && data.unattributed.observations > 0 && <Text variant="small">
      Unattributed usage: {plural(data.unattributed.observations, "response")}, {formatTokens(data.unattributed.tokens)} tokens, {cost(data.unattributed)}.
    </Text>}
    {data && <Text variant="small">{data.handoffMethod}</Text>}
  </Stack>;
}
