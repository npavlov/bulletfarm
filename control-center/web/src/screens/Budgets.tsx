import { AbortRun } from "./AbortRun";
import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, Link, Loader, Meter, Panel, Row, Select, Stack, TextField } from "../design-system";

type Budget = components["schemas"]["BudgetMeter"];
type Change = components["schemas"]["BudgetChange"];
const labels = { run: "Run", day: "Today (UTC)", witness: "Code Review today (UTC)" } as const;

function useBudgets(run: string, revision: number) {
  const [meters, setMeters] = useState<Budget[]>();
  const [error, setError] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    setMeters(undefined);
    setError("");
    async function load() {
      try {
        const r = await fetch("/api/v1/budgets?run=" + encodeURIComponent(run), { signal: controller.signal });
        const body = await r.json();
        if (!r.ok) throw new Error(body.message || "Could not read budgets.");
        if (!controller.signal.aborted) { setMeters(body); setError(""); }
      } catch (err) {
        if (!controller.signal.aborted) setError(err instanceof Error ? err.message : "Could not read budgets.");
      }
    }
    void load();
    const refreshVisible = () => { if (!document.hidden) void load(); };
    const timer = window.setInterval(refreshVisible, 30_000);
    document.addEventListener("visibilitychange", refreshVisible);
    window.addEventListener("bulletfarm-budget-change", load);
    return () => {
      controller.abort();
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", refreshVisible);
      window.removeEventListener("bulletfarm-budget-change", load);
    };
  }, [run, revision]);
  return { meters, error };
}

function routeRun() {
  return /^#\/(?:features|runs)\/(?!new(?:\/|$))([a-z0-9][a-z0-9-]*)(?:\/|$)/.exec(window.location.hash)?.[1] ?? "";
}

export function BudgetWarnings() {
  const [run, setRun] = useState(routeRun);
  useEffect(() => {
    const update = () => setRun(routeRun());
    window.addEventListener("hashchange", update);
    return () => window.removeEventListener("hashchange", update);
  }, []);
  const { meters } = useBudgets(run, 0);
  return <BudgetAlerts meters={meters} linkToSettings />;
}

function BudgetAlerts({ meters, linkToSettings = false }: { meters?: Budget[]; linkToSettings?: boolean }) {
  const alerts = meters?.filter(m => m.status === "warning" || m.status === "exhausted");
  if (!alerts?.length) return null;
  return <Stack>{alerts.map(m => <Banner key={m.scope} tone={m.status === "exhausted" ? "bad" : "wait"}
    action={linkToSettings && <Link href="#/guzzoline/budgets">Manage budget</Link>}>
    {labels[m.scope]}{m.run && ` ${m.run}`} has used {m.used.toLocaleString()} of {m.limit.toLocaleString()} tokens.
    {m.status === "exhausted" && " Raise the limit to release affected steps, or abort the run."}
  </Banner>)}</Stack>;
}

export function Budgets() {
  const [run, setRun] = useState("");
  const [selected, setSelected] = useState("");
  const [scope, setScope] = useState<Budget["scope"]>("run");
  const [limit, setLimit] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [problem, setProblem] = useState("");
  const [revision, setRevision] = useState(0);
  const { meters, error } = useBudgets(selected, revision);
  const valid = /^\d+$/.test(limit) && Number.isSafeInteger(Number(limit));
  async function save(inherit: boolean) {
    setBusy(true); setMessage(""); setProblem("");
    const change: Change = { scope, run: scope === "run" ? selected : undefined,
      ...(inherit ? {inherit:true} : {limit:Number(limit)}) };
    try {
      const response = await fetch("/api/v1/budgets", { method: "PUT", headers: {"Content-Type":"application/json"}, body:JSON.stringify(change) });
      if (!response.ok) throw new Error((await response.json()).message || "Could not update the budget.");
      setMessage(inherit ? "Restored the city run limit." : "Saved the token limit.");
      setLimit("");
      window.dispatchEvent(new Event("bulletfarm-budget-change"));
    } catch (err) { setProblem(err instanceof Error ? err.message : "Could not update the budget."); }
    finally { setBusy(false); }
  }
  return <Panel title="Token budgets"><Stack>
    <BudgetAlerts meters={meters} />
    <TextField label="Run ID" hint="Leave empty for city defaults." value={run} onChange={setRun} />
    <Row><Button size="sm" onClick={() => {setSelected(run.trim());setRevision(n=>n+1);setMessage("");}}>Inspect budgets</Button></Row>
    {(error || problem) && <Banner tone="bad">{problem || error}</Banner>}
    {message && <Banner tone="idle">{message}</Banner>}
    {meters ? <>
      <DataTable label="Token budget limits" columns={[{key:"name",label:"Budget"},{key:"used",label:"Tokens used"},{key:"limit",label:"Limit"},{key:"status",label:"Status"}]}
        rows={meters.map(m => ({id:m.scope,name:labels[m.scope] + (m.run ? ` · ${m.run}` : ""),used:m.used.toLocaleString(),limit:m.limit ? m.limit.toLocaleString() : "Unlimited",status:m.status}))} />
      {selected && meters.some(m => m.status === "exhausted") && <AbortRun key={selected} id={selected} />}
      {meters.filter(m => m.limit > 0 && (m.scope !== "run" || selected)).map(m => <Meter key={m.scope} label={labels[m.scope]} value={m.used} max={m.limit} unit="tokens" />)}
    </> : !error && <Loader label="Reading token limits" />}
    <Select label="Budget to change" options={[{value:"run",label:selected ? `Run ${selected}` : "Default for each run"},
      {value:"day",label:labels.day},{value:"witness",label:labels.witness}]} value={scope} onChange={setScope} />
    <TextField label="Token limit" hint="Zero removes the limit." value={limit} onChange={setLimit} />
    <Row><Button tone="primary" loading={busy} disabled={!valid || run.trim() !== selected} onClick={()=>void save(false)}>Save limit</Button>
      {scope === "run" && selected && meters?.some(m => m.override) &&
        <Button disabled={busy} onClick={()=>void save(true)}>Use city run limit</Button>}
    </Row>
  </Stack></Panel>;
}
