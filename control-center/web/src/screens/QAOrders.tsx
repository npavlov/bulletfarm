import { useState } from "react";
import type { QaOrder, QaOrderFeed } from "../api/qaOrders";
import { qaOrderRequest } from "../api/qaOrders";
import { Banner, Button, ConfirmDialog, Loader, Mono, OrderCard, Panel, Row, Stack } from "../design-system";
import { QAOrderEditor } from "./QAOrderEditor";

export function QAOrders({ feed }: { feed: QaOrderFeed }) {
  const { orders, refresh } = feed;
  const [problem, setProblem] = useState("");
  const [busy, setBusy] = useState(false);
  const [editor, setEditor] = useState<QaOrder>();
  const [removing, setRemoving] = useState<QaOrder>();
  async function change(path: string, method: string, body?: unknown) {
    setBusy(true); setProblem("");
    try {
      await qaOrderRequest(path, { method, headers: body === undefined ? undefined : { "Content-Type": "application/json" },
        body: body === undefined ? undefined : JSON.stringify(body) });
      await refresh();
      return true;
    } catch (error) {
      setProblem(error instanceof Error ? error.message : "Could not update the QA automation.");
      return false;
    } finally { setBusy(false); }
  }
  if (editor) return <QAOrderEditor order={editor} error={problem} busy={busy}
    onCancel={() => { setProblem(""); setEditor(undefined); }}
    onSave={async (name, settings) => {
      if (await change("/" + encodeURIComponent(name), "PUT", settings)) setEditor(undefined);
    }} />;
  return <Stack>
    <Panel title="AI Manual QA automations" actions={<Button size="sm" disabled={busy} onClick={() => void refresh()}>Refresh</Button>}>
      {(problem || feed.error) && <Banner tone="bad">{problem || feed.error}</Banner>}
      {!orders && !feed.error && <Loader label="Reading QA automations" />}
      {orders?.map(order => <OrderCard key={order.name} kind="qa"
        repo={[order.host, order.repository].filter(Boolean).join("/")}
        forge={order.forge === "github" ? "GitHub" : "GitLab"}
        filters={["Draft → ready for review", `Pinned-revision QA every ${order.interval || "5m"}`, ...(order.rig ? [`Rig: ${order.rig}`] : [])]}
        enabled={order.enabled} disabled={busy}
        actions={<Row><Mono>{order.name}</Mono>
          <Button size="sm" disabled={busy} onClick={() => { setProblem(""); setEditor(order); }}>Edit automation</Button>
          <Button size="sm" tone="danger" disabled={busy} onClick={() => setRemoving(order)}>Remove automation</Button>
        </Row>}
        onEnabledChange={enabled => { void change("/" + encodeURIComponent(order.name) + "/enabled", "PUT", { enabled }); }} />)}
    </Panel>
    <ConfirmDialog open={!!removing} title="Remove QA automation?" confirmLabel="Remove automation" tone="danger" loading={busy}
      onCancel={() => { if (!busy) setRemoving(undefined); }}
      onConfirm={async () => { if (removing) { await change("/" + encodeURIComponent(removing.name), "DELETE"); setRemoving(undefined); } }}>
      Stop automatic QA for {removing?.repository}. Existing QA reports stay available.
    </ConfirmDialog>
  </Stack>;
}
