import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, Grid, Link, Panel, Skeleton, Stack, Stat } from "../design-system";
import { runRequest } from "./runApi";
import { overheadLabel, usageGroupId } from "./format";
import { formatCost, formatTokens, humanize } from "./runWords";

type Detail = components["schemas"]["RunDetail"];
type Group = components["schemas"]["UsageGroup"];
type Grouping = "role" | "model" | "effort" | "unit";

const titles: Record<Grouping, string> = { role: "By role", model: "By model", effort: "By reasoning effort", unit: "By unit" };
const columnTitles: Record<Grouping, string> = { role: "Role", model: "Model", effort: "Effort", unit: "Unit" };

/** This run's measured tokens and cost, by role, model, reasoning effort and unit: the Tokens tab. Read when the tab opens. */
export function RunTokens({ run, detail }: { run: string; detail: Detail }) {
  const groupings: Grouping[] = detail.run.kind === "feature" ? ["role", "model", "effort", "unit"] : ["role", "model", "effort"];
  const [groups, setGroups] = useState<Partial<Record<Grouping, Group[]>>>();
  const [error, setError] = useState("");
  const [revision, setRevision] = useState(0);
  const key = groupings.join(",");
  useEffect(() => {
    const controller = new AbortController();
    setError("");
    Promise.all(key.split(",").map(group => runRequest<Group[]>(`/api/v1/usage?group=${group}&run=${encodeURIComponent(run)}`, { signal: controller.signal })
      .then(rows => [group, rows] as const)))
      .then(entries => { if (!controller.signal.aborted) setGroups(Object.fromEntries(entries)); })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") setError(e.message); });
    return () => controller.abort();
  }, [run, key, revision]);

  const byRole = groups?.role ?? [];
  const measured = byRole.reduce((sum, group) => sum + group.tokens, 0);
  const priced = byRole.every(group => group.costMicrousd != null);
  const cost = byRole.reduce((sum, group) => sum + (group.costMicrousd ?? 0), 0);
  const unpriced = byRole.reduce((sum, group) => sum + group.unpriced, 0);
  // Nothing recorded is missing telemetry, not zero spend: say so, as Progress › Details does.
  const unmeasured = detail.tokens == null && groups != null && byRole.length === 0;
  return <Stack>
    {error && <Banner tone="bad" action={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Retry</Button>}>{error}</Banner>}
    <Panel title="Tokens">
      <Stack>
        <Grid min="sm">
          {unmeasured
            ? <Stat label="Recorded tokens" value="Not measured" note="No agent response has been recorded for this run." />
            : (detail.tokens != null || groups) && <Stat label="Recorded tokens" value={formatTokens(detail.tokens ?? measured)} />}
          {groups && !unmeasured && <Stat label="Cost" value={priced ? formatCost(cost) : `${formatCost(cost)}+`}
            note={!priced ? "Some responses have no price yet." : undefined} />}
          {groups && !unmeasured && <Stat label="Unpriced responses" value={formatTokens(unpriced)} />}
        </Grid>
        <Link href="#/guzzoline" variant="standalone">Open Guzzoline for all spend</Link>
      </Stack>
    </Panel>
    {!groups && !error && <Skeleton variant="table" label="Reading this run's token usage" rows={4} />}
    {groups && !unmeasured && groupings.map(grouping => <Panel key={grouping} title={titles[grouping]}>
      <DataTable label={`Tokens ${titles[grouping].toLowerCase()}`} density="compact"
        rows={(groups[grouping] ?? []).map(group => ({ ...group, id: usageGroupId(group) }))}
        defaultSort={{ key: "tokens", direction: "descending" }}
        empty="No measured usage for this run yet."
        columns={[
          { key: "label", label: columnTitles[grouping],
            render: group => overheadLabel(grouping === "role" ? humanize(group.label || group.key) : group.label || group.key, group.sessionOverhead) },
          { key: "tokens", label: "Tokens", numeric: true, sortable: true, render: group => formatTokens(group.tokens) },
          { key: "input", label: "Input", numeric: true, hideBelow: "narrow", render: group => formatTokens(group.input) },
          { key: "output", label: "Output", numeric: true, hideBelow: "narrow", render: group => formatTokens(group.output) },
          { key: "cost", label: "Cost", numeric: true, sortValue: group => group.costMicrousd ?? -1, sortable: true, render: group => formatCost(group.costMicrousd) },
        ]} />
    </Panel>)}
  </Stack>;
}
