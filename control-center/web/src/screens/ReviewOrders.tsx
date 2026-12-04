import { useCallback, useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, EmptyState, Link, Loader, OrderCard, PageHeader, Stack } from "../design-system";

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
      await refresh();
      return true;
    } catch (err) {
      setProblem(err instanceof Error ? err.message : "Could not update the watch.");
      return false;
    } finally {
      setBusy(false);
    }
  }

  return <Stack>
    <PageHeader title="WITNESS" />
    <Link href="#/showcase">Control center</Link>
    {problem && <Banner tone="bad">{problem}</Banner>}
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
      onEnabledChange={(enabled) => { void change("/" + encodeURIComponent(order.name) + "/enabled", "PUT", { enabled }); }}
    />)}
  </Stack>;
}
