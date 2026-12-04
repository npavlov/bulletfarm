import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Chart, DataTable, Loader, Panel, Select, Stack } from "../design-system";

type Usage = components["schemas"]["UsageGroup"];
const groups = [{value:"day", label:"Day (UTC)"}, {value:"track", label:"Track"}, {value:"role", label:"Role"}, {value:"model", label:"Model"}, {value:"run", label:"Runs and reviews"}];
const money = new Intl.NumberFormat(undefined, {style:"currency", currency:"USD", maximumFractionDigits:6});

export function Spend({ revision }: { revision: number }) {
  const [group,setGroup] = useState("day");
  const [run,setRun] = useState("");
  const [rows,setRows] = useState<Usage[]>();
  const [error,setError] = useState("");
  const [reload,setReload] = useState(0);
  const title = run ? `Units of ${run}` : (groups.find(g => g.value===group)?.label ?? group);
  useEffect(() => {
    const controller = new AbortController();
    setRows(undefined); setError("");
    const params = new URLSearchParams({group:run ? "unit" : group});
    if (run) params.set("run",run);
    async function load() {
      const response = await fetch(`/api/v1/usage?${params}`,{signal:controller.signal});
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "Could not read spend.");
      if (!controller.signal.aborted) setRows(data);
    }
    load().catch((err: Error) => {if (!controller.signal.aborted) setError(err.message);});
    return () => controller.abort();
  },[group,run,revision,reload]);
  return <Panel title="Recorded spend" actions={<Button size="sm" onClick={()=>setReload(n=>n+1)}>Refresh spend</Button>}><Stack>
    <Select label="Break down by" options={groups} value={group} onChange={g=>{setGroup(g);setRun("");}} />
    {run && <Button size="sm" onClick={()=>setRun("")}>Back to runs and reviews</Button>}
    {error ? <Banner tone="bad">{error}</Banner> : rows ? <>
      {group !== "run" && <Chart title={`Tokens by ${title}`} kind={group==="day" ? "line" : "stacked"} unit="tokens"
        categories={rows.map(r=>r.label)} series={[
          {name:"Input",values:rows.map(r=>r.input)}, {name:"Output",values:rows.map(r=>r.output)},
          {name:"Cache read",values:rows.map(r=>r.cacheRead)}, {name:"Cache write",values:rows.map(r=>r.cacheWrite)}
        ]} />}
      <DataTable label={title} columns={[
        {key:"label",label:title}, ...(group==="run" ? [{key:"track",label:"Track"}] : []),
        {key:"tokens",label:"Tokens",numeric:true},{key:"cost",label:"Cost (USD)",numeric:true},
        ...(group==="run" && !run ? [{key:"units",label:"Assignments"}] : []),
      ]} rows={rows.map(r=>({...r,id:r.key||"unattributed", tokens:r.tokens.toLocaleString(),cost:r.costMicrousd==null ? "Unpriced" : money.format(r.costMicrousd/1_000_000),
        units:r.key && <Button size="sm" onClick={()=>setRun(r.key)}>Units of {r.key}</Button>}))} empty="No measured usage." />
    </> : <Loader label="Reading measured spend" />}
  </Stack></Panel>;
}
