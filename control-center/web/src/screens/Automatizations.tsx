import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import type { ReviewOrderFeed } from "../api/reviewOrders";
import { reviewOrderRequest } from "../api/reviewOrders";
import { ReviewOrderEditor } from "./ReviewOrderEditor";
import { ReviewOrders } from "./ReviewOrders";
import { Banner, Button, DataTable, Link, Loader, PageHeader, Panel, Pill, Row, Stack } from "../design-system";

export function Automatizations({ feed, onNew }: { feed: ReviewOrderFeed; onNew(): void }) {
  return <Stack>
    <PageHeader title="Automatizations" actions={<Button tone="primary" onClick={onNew}>New Automations</Button>} />
    <ReviewOrders feed={feed} />
    <Row><Link href="#/automatizations/code-review/history">Review history</Link>
      <Link href="#/automatizations/scheduled">Scheduled orders</Link></Row>
  </Stack>;
}

export function AutomationTypes({ onCodeReview }: { onCodeReview(): void }) {
  return <Stack><Link href="#/automatizations">All automatizations</Link>
    <PageHeader title="New Automations" />
    <Panel title="Automation type"><Stack>
      <Button onClick={onCodeReview}>Code review</Button>
      <Button disabled>AI Manual QA (planned)</Button>
    </Stack></Panel>
  </Stack>;
}

export function NewCodeReview({ onSaved, onCancel }: { onSaved(): void; onCancel(): void }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  return <ReviewOrderEditor busy={busy} error={error} onCancel={onCancel}
    onSave={async (name, settings) => {
      setBusy(true); setError("");
      try {
        await reviewOrderRequest("/" + encodeURIComponent(name), {
          method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(settings),
        });
        onSaved();
      } catch (e) {
        setError((e as Error).message);
        setBusy(false);
      }
    }} />;
}

export function ScheduledOrders() {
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
    <Link href="#/automatizations">All automatizations</Link>
    <PageHeader title="Scheduled orders" />
    <Panel title="City orders" actions={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Refresh</Button>}>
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
