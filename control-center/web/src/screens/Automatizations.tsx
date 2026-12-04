import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, Link, Loader, PageHeader, Panel, Pill, Stack } from "../design-system";

export function Automatizations() {
  const [orders, setOrders] = useState<components["schemas"]["Order"][]>();
  const [error, setError] = useState("");
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    async function read() {
      const response = await fetch("/api/v1/orders", { signal: controller.signal });
      if (!response.ok) throw new Error("Could not read scheduled automations.");
      const list: components["schemas"]["OrderList"] = await response.json();
      if (!controller.signal.aborted) { setOrders(list.orders); setError(""); }
    }
    read().catch((e: Error) => { if (!controller.signal.aborted) setError(e.message); });
    return () => controller.abort();
  }, [revision]);
  return <Stack gap={5}>
    <PageHeader title="Automatizations" />
    <Panel title="Code review" actions={<Link href="#/automatizations/code-review">Configure code review</Link>}>
      Review new pull and merge requests in watched repositories.
    </Panel>
    <Panel title="Scheduled automations" actions={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Refresh</Button>}>
      {error && <Banner tone="bad">{error}</Banner>}
      {!orders && !error && <Loader label="Reading scheduled automations" />}
      {orders && <DataTable label="Scheduled automations" rows={orders.map(o => ({ ...o, id: o.scopedName }))}
        empty="No automations scheduled in this city." columns={[
          { key: "scopedName", label: "Order", sortable: true },
          { key: "trigger", label: "Trigger", render: o => o.schedule || o.interval || o.on || o.trigger },
          { key: "enabled", label: "Status", render: o => <Pill tone={o.enabled ? "ok" : "idle"}>{o.enabled ? "Enabled" : "Disabled"}</Pill> },
        ]} />}
    </Panel>
  </Stack>;
}
