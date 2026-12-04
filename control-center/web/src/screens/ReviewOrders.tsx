import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, ConfirmDialog, EmptyState, Loader, Mono, OrderCard, Panel, Row, Stack } from "../design-system";

import { reviewOrderRequest, type ReviewOrderFeed } from "../api/reviewOrders";
import { ManualReview } from "./ManualReview";
import { ReviewOrderEditor } from "./ReviewOrderEditor";

type Order = components["schemas"]["ReviewOrder"];

function filterLabels(order: Order): string[] {
  const f = order.filters;
  if (!f) return [];
  const labels: string[] = [];
  for (const [label, values] of [
    ["Authors", f.authors], ["Labels", f.labels_include], ["Exclude labels", f.labels_exclude],
    ["Target", f.target_branches], ["Paths", f.paths],
  ] as const) {
    if (values?.length) labels.push(`${label}: ${values.join(", ")}`);
  }
  if (f.skip_drafts) labels.push("Skip drafts");
  if (f.max_changed_lines) labels.push(`Up to ${f.max_changed_lines} changed lines`);
  return labels;
}

export function ReviewOrders({ feed }: { feed: ReviewOrderFeed }) {
  const { orders, refresh } = feed;
  const [problem, setProblem] = useState("");
  const [busy, setBusy] = useState(false);
  const [editor, setEditor] = useState<Order>();
  const [manual, setManual] = useState<Order>();
  const [removing, setRemoving] = useState<Order>();

  async function change(path: string, method: string, body?: unknown) {
    setBusy(true);
    setProblem("");
    try {
      await reviewOrderRequest(path, {
        method,
        headers: body === undefined ? undefined : { "Content-Type": "application/json" },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      await refresh();
      return true;
    } catch (err) {
      setProblem(err instanceof Error ? err.message : "Could not update the watch.");
      return false;
    } finally {
      setBusy(false);
    }
  }

  if (manual) return <ManualReview order={manual.name} onClose={() => setManual(undefined)} />;
  if (editor) return <ReviewOrderEditor
    order={editor}
    error={problem}
    busy={busy}
    onCancel={() => { setProblem(""); setEditor(undefined); }}
    onSave={async (name, settings) => {
      const saved = await change("/" + encodeURIComponent(name), "PUT", settings);
      if (saved) setEditor(undefined);
    }}
  />;
  return <Stack>
    <Panel title="Configured automations" actions={<Button size="sm" disabled={busy} onClick={() => void refresh()}>Refresh</Button>}>
    {(problem || feed.error) && <Banner tone="bad">{problem || feed.error}</Banner>}
    {!orders && !feed.error && <Loader label="Reading configured automations" />}
    {orders?.length === 0 && <EmptyState title="No automations yet">Choose New Automations to set one up.</EmptyState>}
    {orders?.map((order) => <OrderCard
      key={order.name}
      repo={[order.host, order.repository].filter(Boolean).join("/")}
      forge={order.forge === "github" ? "GitHub" : "GitLab"}
      mode={order.mode ?? "report"}
      filters={filterLabels(order)}
      enabled={order.enabled}
      disabled={busy}
      actions={<Row>
        <Mono>{order.name}</Mono>
        <Button size="sm" disabled={busy} onClick={() => setManual(order)}>Review now</Button>
        <Button size="sm" disabled={busy} onClick={() => { setProblem(""); setEditor(order); }}>Edit watch</Button>
        <Button size="sm" tone="danger" disabled={busy} onClick={() => setRemoving(order)}>Remove watch</Button>
      </Row>}
      onEnabledChange={(enabled) => { void change("/" + encodeURIComponent(order.name) + "/enabled", "PUT", { enabled }); }}
    />)}
    </Panel>
    <ConfirmDialog open={!!removing} title="Remove watch?" confirmLabel="Remove watch" tone="danger" loading={busy}
      onCancel={() => { if (!busy) setRemoving(undefined); }}
      onConfirm={async () => {
        if (removing) {
          await change("/" + encodeURIComponent(removing.name), "DELETE");
          setRemoving(undefined);
        }
      }}>
      Stop watching {removing?.repository}. Existing review history stays available.
    </ConfirmDialog>
  </Stack>;
}
