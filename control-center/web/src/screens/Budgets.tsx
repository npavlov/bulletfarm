import { useEffect, useMemo, useState } from "react";
import type { components } from "../api/schema";
import { json, problem, request } from "../api/client";
import { useResource } from "../api/resource";
import {
  Banner, Button, DataTable, Dialog, FilterBar, Grid, Meter, Pill, Select, Stack, Text, TextField, useToast,
} from "../design-system";
import { AbortRun } from "./AbortRun";
import { formatTokens } from "./format";
import { useReportFreshness } from "./pageFreshness";
import { budgetWord } from "./vocabulary";

type Budget = components["schemas"]["BudgetMeter"];
type Change = components["schemas"]["BudgetChange"];
type Run = components["schemas"]["Run"];
const labels = { run: "Each run", day: "Today (UTC)", witness: "Code Review today (UTC)" } as const;
const budgetChanged = "bulletfarm-budget-change";

function routeRun() {
  return /^#\/(?:features|runs)\/(?!new(?:\/|$))([a-z0-9][a-z0-9-]*)(?:\/|$)/.exec(window.location.hash)?.[1] ?? "";
}

function useBudgets(run: string) {
  const meters = useResource<Budget[]>("/api/v1/budgets?run=" + encodeURIComponent(run), { interval: 30_000, failure: "Could not read budgets.", events: ["run."] });
  const { refresh } = meters;
  useEffect(() => {
    window.addEventListener(budgetChanged, refresh);
    return () => window.removeEventListener(budgetChanged, refresh);
  }, [refresh]);
  return meters;
}

function scopeLabel(meter: Budget): string {
  return meter.scope === "run" && meter.run ? `Run ${meter.run}` : labels[meter.scope];
}

/** A budget close to or over its limit, on every page: one banner at most, with Edit limits. */
export function BudgetWarnings() {
  const [run, setRun] = useState(routeRun);
  useEffect(() => {
    const update = () => setRun(routeRun());
    window.addEventListener("hashchange", update);
    return () => window.removeEventListener("hashchange", update);
  }, []);
  const { data: meters } = useBudgets(run);
  const alerts = meters?.filter(m => m.status === "warning" || m.status === "exhausted") ?? [];
  const worst = alerts.find(m => m.status === "exhausted") ?? alerts[0];
  if (!worst) return null;
  return <Banner tone={worst.status === "exhausted" ? "bad" : "wait"}
    action={<Button size="sm" href="#/guzzoline/budgets">Edit limits</Button>}>
    {scopeLabel(worst)} has used {formatTokens(worst.used)} of {formatTokens(worst.limit)} tokens.
    {worst.status === "exhausted" ? " Raise the limit to release affected steps, or abort the run." : ""}
    {alerts.length > 1 ? ` ${alerts.length - 1} more ${alerts.length === 2 ? "budget is" : "budgets are"} close to or over the limit.` : ""}
  </Banner>;
}

/** Edits one limit. The primary button says what saving does, so it is the confirmation. */
function EditLimitsDialog({ run, meters, onClose }: { run: string; meters: readonly Budget[]; onClose: () => void }) {
  const toast = useToast();
  const [scope, setScope] = useState<Budget["scope"]>("run");
  const current = meters.find(m => m.scope === scope);
  const [limit, setLimit] = useState(current?.limit ? String(current.limit) : "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const valid = /^\d+$/.test(limit) && Number.isSafeInteger(Number(limit));
  const raising = valid && current && current.limit > 0 && (Number(limit) === 0 || Number(limit) > current.limit) && current.status === "exhausted";
  const target = scope === "run" ? (run ? `run ${run}` : "each run") : labels[scope].toLowerCase();
  async function save(inherit: boolean) {
    setBusy(true);
    setError(undefined);
    const change: Change = { scope, run: scope === "run" && run ? run : undefined, ...(inherit ? { inherit: true } : { limit: Number(limit) }) };
    try {
      await request("/api/v1/budgets", json("PUT", change), "Could not update the budget.");
      toast.show("ok", inherit ? `Run ${run} uses the city run limit again.` : Number(limit) === 0
        ? `Removed the token limit for ${target}.` : `Token limit for ${target} set to ${formatTokens(Number(limit))}.`);
      window.dispatchEvent(new Event(budgetChanged));
      onClose();
    } catch (e) {
      setError(problem(e, "Could not update the budget."));
      setBusy(false);
    }
  }
  return <Dialog open title="Edit limits" onClose={onClose} dismissible={!busy}
    actions={<>
      <Button disabled={busy} onClick={onClose}>Cancel</Button>
      {scope === "run" && run && current?.override && <Button disabled={busy} onClick={() => void save(true)}>Use city run limit</Button>}
      <Button tone="primary" loading={busy} disabled={!valid} onClick={() => void save(false)}>
        {raising ? "Raise limit and release steps" : Number(limit) === 0 && valid ? "Remove limit" : "Save limit"}
      </Button>
    </>}>
    <Stack>
      <Select label="Budget" value={scope} onChange={value => { setScope(value); const m = meters.find(x => x.scope === value); setLimit(m?.limit ? String(m.limit) : ""); }}
        options={[{ value: "run", label: run ? `Run ${run}` : "Default for each run" }, { value: "day", label: labels.day }, { value: "witness", label: labels.witness }]} />
      <TextField label="Token limit" type="number" hint="Zero removes the limit." value={limit} onChange={setLimit}
        error={limit && !valid ? "Enter a whole number of tokens." : undefined} />
      {current && <Text variant="small">Used so far: {formatTokens(current.used)} tokens.</Text>}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}

/** Guzzoline › Budgets: a meter per scope, a run picker for one run's budget, and Edit limits in a dialog. */
export function Budgets({ editing, onEditClose }: { editing: boolean; onEditClose: () => void }) {
  const [run, setRun] = useState("");
  const meters = useBudgets(run);
  const runs = useResource<components["schemas"]["RunList"]>("/api/v1/runs", { interval: 60_000, failure: "Could not read the runs." });
  useReportFreshness([meters], "budgets could not be read");
  const runOptions = useMemo(() => (runs.data?.runs ?? []).map((r: Run) => ({ value: r.id, label: `${r.title || r.id} · ${r.id}` })), [runs.data]);
  const data = meters.data;
  return <Stack>
    {meters.error && !data && <Banner tone="bad" detail={meters.error.detail}
      action={<Button size="sm" onClick={meters.refresh}>Retry</Button>}>{meters.error.message}</Banner>}
    <FilterBar onClear={run ? () => setRun("") : undefined}>
      <Select label="Run" value={run} onChange={setRun} options={[{ value: "", label: "City defaults" }, ...runOptions]} />
    </FilterBar>
    {data && <Grid min="sm">
      {data.filter(m => m.limit > 0).map(m => <Meter key={m.scope} label={scopeLabel(m)} value={m.used} max={m.limit} unit="tokens" />)}
    </Grid>}
    {(data || !meters.error) && <DataTable label="Token budget limits" density="compact" loading={!data} columns={[
      { key: "name", label: "Budget" }, { key: "used", label: "Tokens used", numeric: true }, { key: "limit", label: "Limit", numeric: true },
      { key: "status", label: "State", render: row => { const s = budgetWord(row.status); return <Pill tone={s.tone}>{s.word}</Pill>; } },
    ]} rows={(data ?? []).map(m => ({ id: m.scope, name: scopeLabel(m) + (m.override ? " (own limit)" : ""), used: formatTokens(m.used),
      limit: m.limit ? formatTokens(m.limit) : "Unlimited", status: m.status }))} />}
    {run && data?.some(m => m.status === "exhausted") && <AbortRun key={run} id={run} />}
    {editing && data && <EditLimitsDialog run={run} meters={data} onClose={onEditClose} />}
  </Stack>;
}
