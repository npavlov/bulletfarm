import { useCallback, useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, ConfirmDialog, EmptyState, Link, Loader, OrderCard, PageHeader, Row, Stack } from "../design-system";

import { ManualReview } from "./ManualReview";
import { ReviewHistory } from "./ReviewHistory";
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

async function request(path = "", options?: RequestInit): Promise<Response> {
  const response = await fetch("/api/v1/review-orders" + path, options);
  if (!response.ok) {
    const detail = await response.json().catch(() => null);
    throw new Error(detail?.message || `The watch request failed (HTTP ${response.status}).`);
  }
  return response;
}

export function ReviewOrders() {
  const [orders, setOrders] = useState<Order[]>();
  const [problem, setProblem] = useState("");
  const [busy, setBusy] = useState(false);
  const [editor, setEditor] = useState<Order | "new">();
  const [manual, setManual] = useState<Order>();
  const [removing, setRemoving] = useState<Order>();

  const refresh = useCallback(async (signal?: AbortSignal) => {
    const response = await request("", { signal });
    const result: { orders: Order[] } = await response.json();
    if (!signal?.aborted) setOrders(result.orders);
  }, []);

  useEffect(() => {
    const controller = new AbortController();
    refresh(controller.signal).catch((err: Error) => {
      if (!controller.signal.aborted) setProblem(err.message);
    });
    return () => controller.abort();
  }, [refresh]);

  async function change(path: string, method: string, body?: unknown) {
    setBusy(true);
    setProblem("");
    try {
      await request(path, {
        method,
        headers: body === undefined ? undefined : { "Content-Type": "application/json" },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      try {
        await refresh();
      } catch {
        setProblem("The change was saved. Refresh to read the updated watches.");
      }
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
    order={editor === "new" ? undefined : editor}
    error={problem}
    busy={busy}
    onCancel={() => { setProblem(""); setEditor(undefined); }}
    onSave={async (name, settings) => {
      const saved = await change("/" + encodeURIComponent(name), editor === "new" ? "POST" : "PUT", settings);
      if (saved) setEditor(undefined);
    }}
  />;
  return <Stack>
    <PageHeader title="WITNESS" actions={<Button tone="primary" disabled={busy} onClick={() => { setProblem(""); setEditor("new"); }}>Create watch</Button>} />
    <Link href="#/showcase">Control center</Link>
    {problem && <Banner tone="bad" action={<Button size="sm" onClick={() => {
      refresh().then(() => setProblem("")).catch((err: Error) => setProblem(err.message));
    }}>Refresh</Button>}>{problem}</Banner>}
    {!orders && !problem && <Loader label="Reading review watches" />}
    {orders?.length === 0 && <EmptyState title="No review watches">Create a watch to review new pull or merge requests.</EmptyState>}
    {orders?.map((order) => <OrderCard
      key={order.name}
      repo={[order.host, order.repository].filter(Boolean).join("/")}
      forge={order.forge === "github" ? "GitHub" : "GitLab"}
      mode={order.mode ?? "report"}
      filters={filterLabels(order)}
      enabled={order.enabled}
      disabled={busy}
      actions={<Row>
        <Button size="sm" disabled={busy} onClick={() => setManual(order)}>Review now</Button>
        <Button size="sm" disabled={busy} onClick={() => { setProblem(""); setEditor(order); }}>Edit watch</Button>
        <Button size="sm" tone="danger" disabled={busy} onClick={() => setRemoving(order)}>Remove watch</Button>
      </Row>}
      onEnabledChange={(enabled) => { void change("/" + encodeURIComponent(order.name) + "/enabled", "PUT", { enabled }); }}
    />)}
    <ReviewHistory />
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
