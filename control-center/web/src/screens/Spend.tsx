import { useMemo } from "react";
import type { components } from "../api/schema";
import { freshnessOf, useResource } from "../api/resource";
import {
  Banner, Button, Chart, DataTable, EmptyState, FilterBar, Freshness, Grid, Link, Mono, PageHeader, Panel, SegmentedControl, Select, Stack,
  Stat, Text, TextField, type DataTableColumn,
} from "../design-system";
import { replaceQuery } from "../routes";
import { formatCost, formatTokens, overheadLabel, usageGroupId } from "./format";
import { ranges, spendRange, utcDay } from "./spendRange";
import { useReportFreshness } from "./pageFreshness";
import { usePageTitle } from "./pageTitle";

type Usage = components["schemas"]["UsageGroup"];
type By = "day" | "track" | "role" | "model" | "effort" | "run";
const groups: readonly { value: By; label: string }[] = [
  { value: "day", label: "Day (UTC)" }, { value: "track", label: "Track" }, { value: "role", label: "Role" },
  { value: "model", label: "Model" }, { value: "effort", label: "Reasoning effort" }, { value: "run", label: "Run or review" },
];
/** The reasoning efforts both harnesses record; "unrecorded" selects responses recorded without one. */
const efforts: readonly { value: string; label: string }[] = [
  { value: "", label: "All efforts" }, { value: "low", label: "low" }, { value: "medium", label: "medium" }, { value: "high", label: "high" },
  { value: "xhigh", label: "xhigh" }, { value: "max", label: "max" }, { value: "unrecorded", label: "Not recorded" },
];

interface Row extends Usage {
  id: string;
}

function percent(part: number, whole: number): string {
  if (whole <= 0) return "0 %";
  const value = (part / whole) * 100;
  return `${value > 0 && value < 1 ? "<1" : Math.round(value)} %`;
}

function Totals({ rows, scope = "All recorded" }: { rows: readonly Usage[]; scope?: string }) {
  const tokens = rows.reduce((sum, row) => sum + row.tokens, 0);
  const cacheRead = rows.reduce((sum, row) => sum + row.cacheRead, 0);
  const priced = rows.filter(row => row.costMicrousd != null);
  const cost = priced.reduce((sum, row) => sum + (row.costMicrousd ?? 0), 0);
  const unpricedTokens = rows.filter(row => row.costMicrousd == null).reduce((sum, row) => sum + row.tokens, 0);
  return <Stack gap={2}>
    <Grid min="sm">
      <Stat label="New tokens" value={formatTokens(tokens - cacheRead)} note={scope} />
      <Stat label="Cache reads" value={formatTokens(cacheRead)} note="Context sent again" />
      <Stat label="Cost" value={priced.length > 0 || tokens === 0 ? formatCost(cost) : "Unpriced"}
        note={tokens === 0 ? "Nothing recorded" : "Priced responses only"} />
      <Stat label="Unpriced" value={percent(unpricedTokens, tokens)} note="Of recorded tokens" />
    </Grid>
    {unpricedTokens > 0 && <Text variant="small">Some tokens have no price. <Link href="#/guzzoline/prices">Add prices</Link> to cost them; published ones are offered there.</Text>}
  </Stack>;
}

function chartFor(rows: readonly Usage[], title: string, by: By | "unit") {
  return <Chart title={`Tokens by ${title}`} kind={by === "day" ? "line" : "stacked"} unit="tokens"
    categories={rows.map(r => overheadLabel(r.label, r.sessionOverhead))} series={[
      { name: "Input", values: rows.map(r => r.input) }, { name: "Output", values: rows.map(r => r.output) },
      { name: "Cache read", values: rows.map(r => r.cacheRead) }, { name: "Cache write", values: rows.map(r => r.cacheWrite) },
    ]} />;
}

/** Guzzoline › Spend: totals, a chart and a table of recorded tokens and cost, broken down and limited by the choices in the address. */
export function Spend({ query = "" }: { query?: string }) {
  const params = new URLSearchParams(query);
  const by = (groups.find(g => g.value === params.get("by"))?.value ?? "day") as By;
  const period = spendRange(params);
  const effort = efforts.find(e => e.value && e.value === params.get("effort"))?.value;
  const window = (period.from ? `&from=${period.from}` : "") + (period.to ? `&to=${period.to}` : "") + (effort ? `&effort=${effort}` : "");
  const usage = useResource<Usage[]>(`/api/v1/usage?group=${by}${window}`, { failure: "Could not read spend." });
  const view = { by: by === "day" ? undefined : by, effort, range: period.range === "all" ? undefined : period.range,
    from: period.range === "custom" ? params.get("from") ?? undefined : undefined, to: period.range === "custom" ? params.get("to") ?? undefined : undefined };
  const update = (patch: Partial<typeof view>) => replaceQuery("guzzoline/spend", { ...view, ...patch });
  useReportFreshness([usage], "spend could not be read");
  const title = groups.find(g => g.value === by)?.label ?? by;
  const rows = useMemo<Row[]>(() => (usage.data ?? []).map(r => ({ ...r, id: usageGroupId(r) })), [usage.data]);
  const columns: DataTableColumn<Row>[] = [
    { key: "label", label: title, sortable: true, render: r => by === "run" && r.key
      ? <Link href={`#/guzzoline/runs/${encodeURIComponent(r.key)}`}>{r.label}</Link> : overheadLabel(r.label, r.sessionOverhead) },
    ...(by === "run" ? [{ key: "track", label: "Track", hideBelow: "narrow" as const }] : []),
    { key: "tokens", label: "New tokens", numeric: true, sortable: true, sortValue: r => r.tokens - r.cacheRead, render: r => formatTokens(r.tokens - r.cacheRead) },
    { key: "cacheRead", label: "Cache reads", numeric: true, sortable: true, hideBelow: "narrow", render: r => formatTokens(r.cacheRead) },
    { key: "cost", label: "Cost (USD)", numeric: true, sortable: true, sortValue: r => r.costMicrousd ?? -1, render: r => formatCost(r.costMicrousd) },
  ];
  return <Stack>
    {usage.error && !usage.data && <Banner tone="bad" detail={usage.error.detail}
      action={<Button size="sm" onClick={usage.refresh}>Retry</Button>}>{usage.error.message}</Banner>}
    {usage.data && <Totals rows={usage.data} scope={effort ? `${period.words} · ${effort === "unrecorded" ? "effort not recorded" : `${effort} effort`}` : period.words} />}
    {usage.data && by !== "run" && usage.data.length > 0 && <Panel>{chartFor(usage.data, title, by)}</Panel>}
    {(usage.data || !usage.error) && <DataTable label={`Spend by ${title}`} density="compact" loading={!usage.data} rows={rows} columns={columns}
      empty={period.range === "all" && !effort ? "No measured usage yet. Spend appears once an agent's responses are recorded."
        : effort ? "No measured usage at this effort in this range." : "No measured usage in this range."}
      emptyAction={period.range !== "all" || effort ? <Button size="sm" onClick={() => update({ range: undefined, from: undefined, to: undefined, effort: undefined })}>Show all</Button> : undefined}
      toolbar={<FilterBar summary={usage.data ? `${rows.length} ${rows.length === 1 ? "row" : "rows"}` : undefined}>
        <Select label="Break down by" options={groups} value={by} onChange={value => update({ by: value === "day" ? undefined : value })} />
        <Select label="Effort" options={efforts} value={effort ?? ""} onChange={value => update({ effort: value || undefined })} />
        <SegmentedControl label="Range" size="sm" options={ranges} value={period.range}
          onChange={range => update(range === "custom"
            ? { range, from: period.from ?? utcDay(new Date(), 6), to: period.to ?? utcDay(new Date()) }
            : { range: range === "all" ? undefined : range, from: undefined, to: undefined })} />
        {period.range === "custom" && <>
          <TextField label="From (UTC)" type="date" value={params.get("from") ?? ""} max={params.get("to") || undefined}
            onChange={from => update({ from: from || undefined })} />
          <TextField label="To (UTC)" type="date" value={params.get("to") ?? ""} min={params.get("from") || undefined}
            error={period.problem} onChange={to => update({ to: to || undefined })} />
        </>}
      </FilterBar>} />}
  </Stack>;
}

/** One run's spend, unit by unit: reached from Spend › Run or review. */
export function RunSpend({ id }: { id: string }) {
  const usage = useResource<Usage[]>(`/api/v1/usage?group=unit&run=${encodeURIComponent(id)}`, { failure: "Could not read this run's spend." });
  // Usage is recorded per run id whether or not the run exists, so the run is read once to tell the two apart.
  const run = useResource<unknown>(`/api/v1/runs/${encodeURIComponent(id)}?progressOnly=true`, { interval: 0, failure: "Could not read the run." });
  const runGone = run.error?.status === 404;
  const missing = runGone && usage.data?.length === 0;
  usePageTitle(missing ? "Run not found · Guzzoline" : undefined);
  const fresh = freshnessOf([usage], "spend could not be read");
  const rows = useMemo<Row[]>(() => (usage.data ?? []).map(r => ({ ...r, id: usageGroupId(r) })), [usage.data]);
  const back = { label: "Guzzoline", href: "#/guzzoline/spend?by=run" };
  if (missing) return <Stack gap={5}>
    <PageHeader title="Run not found" />
    <EmptyState title="No such run" action={<Button href={back.href}>Back to spend by run</Button>}>
      No run has the id <Mono>{id}</Mono> and no usage is recorded for it.
    </EmptyState>
  </Stack>;
  return <Stack gap={5}>
    <PageHeader title={id} titleFace="text" back={back}
      meta={<Text as="span" variant="small">Spend by unit{runGone ? " · The run no longer exists" : <> · <Link href={`#/runs/${encodeURIComponent(id)}`}>Open run</Link></>}</Text>}
      freshness={fresh ? <Freshness {...fresh} /> : undefined} />
    {usage.error && !usage.data && <Banner tone="bad" detail={usage.error.detail}
      action={<Button size="sm" onClick={usage.refresh}>Retry</Button>}>{usage.error.message}</Banner>}
    {usage.data && <Totals rows={usage.data} />}
    {usage.data && usage.data.length > 0 && <Panel>{chartFor(usage.data, "unit", "unit")}</Panel>}
    {(usage.data || !usage.error) && <DataTable label={`Units of ${id}`} density="compact" loading={!usage.data} rows={rows} columns={[
      { key: "label", label: "Unit", sortable: true, render: r => overheadLabel(r.label, r.sessionOverhead) },
      { key: "track", label: "Track", hideBelow: "narrow" },
      { key: "tokens", label: "New tokens", numeric: true, sortable: true, sortValue: r => r.tokens - r.cacheRead, render: r => formatTokens(r.tokens - r.cacheRead) },
    { key: "cacheRead", label: "Cache reads", numeric: true, sortable: true, hideBelow: "narrow", render: r => formatTokens(r.cacheRead) },
      { key: "cost", label: "Cost (USD)", numeric: true, sortable: true, sortValue: r => r.costMicrousd ?? -1, render: r => formatCost(r.costMicrousd) },
    ]} empty="No measured usage for this run." />}
  </Stack>;
}
