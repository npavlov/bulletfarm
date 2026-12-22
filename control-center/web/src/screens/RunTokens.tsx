import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { problem, type Problem } from "../api/client";
import { Banner, Button, DataTable, Grid, Link, Panel, Skeleton, Stack, Stat, Text } from "../design-system";
import { runRequest } from "./runApi";
import { overheadLabel, usageGroupId } from "./format";
import { RunTime } from "./RunTime";
import { formatCost, formatTokens, humanize } from "./runWords";

type Detail = components["schemas"]["RunDetail"];
type Group = components["schemas"]["UsageGroup"];
type Execution = NonNullable<components["schemas"]["UsageReport"]["execution"]>;
type Grouping = "role" | "model" | "effort" | "unit";

const titles: Record<Grouping, string> = { role: "By role", model: "By model", effort: "By reasoning effort", unit: "By unit" };
const columnTitles: Record<Grouping, string> = { role: "Role", model: "Model", effort: "Effort", unit: "Unit" };

/**
 * This run's measured tokens and cost, by role, model, reasoning effort and unit, and where its time went: the Tokens & time tab. Read when the tab opens.
 * `pageProblem`: the run page already says the run could not be read. The tab then adds no banner of its own
 * (one banner per page) and reads again once the page reads the run.
 */
export function RunTokens({ run, detail, pageProblem = false }: { run: string; detail: Detail; pageProblem?: boolean }) {
  const groupings: Grouping[] = detail.run.kind === "feature" ? ["role", "model", "effort", "unit"] : ["role", "model", "effort"];
  const [groups, setGroups] = useState<Partial<Record<Grouping, Group[]>>>();
  const [execution, setExecution] = useState<Execution | null>();
  const [error, setError] = useState<Problem>();
  const [revision, setRevision] = useState(0);
  const key = groupings.join(",");
  useEffect(() => {
    const controller = new AbortController();
    if (pageProblem) return;
    setError(undefined);
    Promise.all(key.split(",").map(group => runRequest<Group[]>(`/api/v1/usage?group=${group}&run=${encodeURIComponent(run)}`, { signal: controller.signal })
      .then(rows => [group, rows] as const)))
      .then(entries => { if (!controller.signal.aborted) setGroups(Object.fromEntries(entries)); })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") setError(problem(e, "Could not read this run's token usage.")); });
    // A run no agent has claimed work of is not in the report yet: 404, not a problem of this tab.
    runRequest<components["schemas"]["UsageReport"]>(`/api/v1/usage/report?run=${encodeURIComponent(run)}`, { signal: controller.signal })
      .then(report => { if (!controller.signal.aborted) setExecution(report.execution ?? null); })
      .catch(() => { if (!controller.signal.aborted) setExecution(null); });
    return () => controller.abort();
  }, [run, key, revision, pageProblem]);

  const byRole = groups?.role ?? [];
  const measured = byRole.reduce((sum, group) => sum + group.tokens, 0);
  // Cache reads are context sent again, at a fraction of the price: counted apart, or they hide the new work.
  const total = detail.tokens ?? measured;
  const cacheRead = detail.tokens != null ? detail.cacheReadTokens : byRole.reduce((sum, group) => sum + group.cacheRead, 0);
  const priced = byRole.every(group => group.costMicrousd != null);
  const cost = byRole.reduce((sum, group) => sum + (group.costMicrousd ?? 0), 0);
  const unpriced = byRole.reduce((sum, group) => sum + group.unpriced, 0);
  // Nothing recorded is missing telemetry, not zero spend: say so, as Progress › Details does.
  const unmeasured = detail.tokens == null && groups != null && byRole.length === 0;
  return <Stack>
    {error && !pageProblem && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Retry</Button>}>
      {error.message}
    </Banner>}
    <Panel title="Tokens">
      <Stack>
        <Grid min="sm">
          {unmeasured
            ? <Stat label="Recorded tokens" value="Not measured" note="No agent response has been recorded for this run." />
            : (detail.tokens != null || groups) && (cacheRead == null
              ? <Stat label="Recorded tokens" value={formatTokens(total)} />
              : <>
                <Stat label="New tokens" value={formatTokens(total - cacheRead)} note="Input, output and cache writes." />
                <Stat label="Cache reads" value={formatTokens(cacheRead)} note="Context sent again, at a fraction of the price." />
              </>)}
          {groups && !unmeasured && <Stat label="Cost" value={priced ? formatCost(cost) : `${formatCost(cost)}+`}
            note={!priced ? "Some responses have no price yet." : undefined} />}
          {groups && !unmeasured && <Stat label="Unpriced responses" value={formatTokens(unpriced)} />}
        </Grid>
        {pageProblem && !groups && <Text variant="muted">Token usage is read again once the control center answers.</Text>}
        <Link href="#/guzzoline" variant="standalone">Open Guzzoline for all spend</Link>
      </Stack>
    </Panel>
    {execution && <RunTime run={run} timing={execution.timing} reason={execution.timingReason} />}
    {!groups && !error && !pageProblem && <Skeleton variant="table" label="Reading this run's token usage" rows={4} />}
    {groups && !unmeasured && groupings.map(grouping => <Panel key={grouping} title={titles[grouping]}>
      <DataTable label={`Tokens ${titles[grouping].toLowerCase()}`} density="compact"
        rows={(groups[grouping] ?? []).map(group => ({ ...group, id: usageGroupId(group) }))}
        defaultSort={{ key: "tokens", direction: "descending" }}
        empty="No measured usage for this run yet."
        columns={[
          { key: "label", label: columnTitles[grouping],
            render: group => overheadLabel(grouping === "role" ? humanize(group.label || group.key) : group.label || group.key, group.sessionOverhead) },
          { key: "tokens", label: "New tokens", numeric: true, sortable: true, sortValue: group => group.tokens - group.cacheRead,
            render: group => formatTokens(group.tokens - group.cacheRead) },
          { key: "cacheRead", label: "Cache reads", numeric: true, sortable: true, render: group => formatTokens(group.cacheRead) },
          { key: "input", label: "Input", numeric: true, hideBelow: "narrow", render: group => formatTokens(group.input) },
          { key: "output", label: "Output", numeric: true, hideBelow: "narrow", render: group => formatTokens(group.output) },
          { key: "cost", label: "Cost", numeric: true, sortValue: group => group.costMicrousd ?? -1, sortable: true, render: group => formatCost(group.costMicrousd) },
        ]} />
    </Panel>)}
  </Stack>;
}
