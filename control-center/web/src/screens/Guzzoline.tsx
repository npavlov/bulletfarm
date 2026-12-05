import { Budgets } from "./Budgets";
import { FormulaUsage } from "./FormulaUsage";
import { Spend } from "./Spend";
import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, Loader, Panel, Stack, TextField } from "../design-system";

type Price = components["schemas"]["ModelPrice"];
const blank: Price = {model: "", input: "", output: "", cacheRead: "", cacheWrite: ""};
const columns = [
  {key: "model", label: "Model"}, {key: "input", label: "Input"}, {key: "output", label: "Output"},
  {key: "cacheRead", label: "Cache read"}, {key: "cacheWrite", label: "Cache write"},
] as const;

export function Guzzoline({ view }: { view: string }) {
  if (view === "guzzoline/budgets") return <Budgets />;
  if (view === "guzzoline/prices") return <ModelPrices />;
  return <Stack><FormulaUsage /><Spend revision={0} /></Stack>;
}

function ModelPrices() {
  const [prices, setPrices] = useState<Price[]>();
  const [edit, setEdit] = useState<Price>(blank);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState("");
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    const controller = new AbortController();
    fetch("/api/v1/prices", {signal: controller.signal}).then(async r => {
      const body = await r.json();
      if (!r.ok) throw new Error(body.message || "Could not read prices.");
      if (!controller.signal.aborted) setPrices(body);
    }).catch((err: Error) => { if (!controller.signal.aborted) setError(err.message); });
    return () => controller.abort();
  }, []);
  async function save() {
    setBusy(true); setError(""); setSaved("");
    try {
      const r = await fetch("/api/v1/prices", {method: "PUT", headers: {"Content-Type":"application/json"}, body:JSON.stringify(edit)});
      const body = await r.json();
      if (!r.ok) throw new Error(body.message || "Could not save the price.");
      setPrices(current => [...(current || []).filter(p => p.model !== body.model), body].sort((a,b) => a.model.localeCompare(b.model)));
      setSaved(`Saved rates for ${body.model}.`);
    } catch (err) { setError(err instanceof Error ? err.message : "Could not save the price."); }
    finally { setBusy(false); }
  }
  return <Stack>
    <Panel title="Model prices · USD per million tokens"><Stack>
      {error && <Banner tone="bad">{error}</Banner>}
      {saved && <Banner tone="idle">{saved}</Banner>}
      {prices ? <DataTable label="Model prices" columns={[...columns, {key:"edit", label:"Actions"}]}
        rows={prices.map(p => ({...p, id:p.model, edit:<Button size="sm" disabled={busy} onClick={() => {setEdit(p); setSaved("");}}>Edit {p.model}</Button>}))}
        empty="No prices configured." /> : !error && <Loader label="Reading model prices" />}
      {columns.map(c => <TextField key={c.key} label={c.label} value={edit[c.key]} disabled={busy}
        onChange={value => setEdit(p => ({...p, [c.key]:value}))} />)}
      <Button tone="primary" loading={busy} disabled={Object.values(edit).some(value => !value.trim())} onClick={() => void save()}>Save model price</Button>
    </Stack></Panel>
  </Stack>;
}
