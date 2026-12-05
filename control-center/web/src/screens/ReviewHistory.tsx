import { useEffect, useState } from "react";
import type { components, operations } from "../api/schema";
import { Banner, Button, DataTable, Link, Loader, Panel, Row, Stack, type DataTableColumn } from "../design-system";

type Entry = components["schemas"]["ReviewHistoryEntry"];
type Page = operations["listReviewHistory"]["responses"][200]["content"]["application/json"];
const pageSize = 50;
const money = new Intl.NumberFormat(undefined, { style: "currency", currency: "USD", maximumFractionDigits: 6 });
function formatReviewedAt(value?: string): string {
  if (!value) return "Unknown";
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? "Unknown" : date.toLocaleString();
}
const columns: readonly DataTableColumn<Entry>[] = [
  { key: "repository", label: "Change", render: (r) => {
    const title = r.repository + (r.forge === "gitlab" ? " !" : " #") + r.changeNumber;
    return r.url ? <Link href={r.url}>{title}</Link> : title;
  } },
  { key: "reviewedAt", label: "Reviewed", render: (r) => formatReviewedAt(r.reviewedAt) },
  { key: "verdict", label: "Verdict" },
  { key: "lanes", label: "Lanes", render: (r) => r.lanes.join(", ") || "Unrecorded" },
  { key: "findingsCount", label: "Findings", numeric: true },
  { key: "posted", label: "Posting", render: (r) => r.posted ? "Posted" : r.verdict === "fail" || r.verdict === "cancel" ? "Not posted" : "Report only" },
  { key: "tokens", label: "Tokens", numeric: true, render: (r) => r.tokens?.toLocaleString() ?? "Unrecorded" },
  { key: "costMicrousd", label: "Cost", numeric: true, render: (r) => r.costMicrousd == null ? "Unpriced" : money.format(r.costMicrousd / 1_000_000) },
];

export function ReviewHistory() {
  const [offset, setOffset] = useState(0);
  const [attempt, setAttempt] = useState(0);
  const [page, setPage] = useState<Page>();
  const [problem, setProblem] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    setPage(undefined);
    setProblem("");
    async function load() {
      const response = await fetch(`/api/v1/review-history?limit=${pageSize}&offset=${offset}`, { signal: controller.signal });
      if (!response.ok) throw new Error(`Could not read review history (HTTP ${response.status}).`);
      const result: Page = await response.json();
      if (!controller.signal.aborted) setPage(result);
    }
    load().catch((err: Error) => { if (!controller.signal.aborted) setProblem(err.message); });
    return () => controller.abort();
  }, [attempt, offset]);
  return <Panel title="Review history"><Stack>
    {problem ? <Banner tone="bad" action={<Button size="sm" onClick={() => setAttempt((value) => value + 1)}>Retry</Button>}>{problem}</Banner>
      : page ? <DataTable label="Completed Code Review reviews" columns={columns} rows={page.reviews} empty="No completed reviews." />
      : <Loader label="Reading review history" />}
    {(offset > 0 || page?.hasMore) && <Row justify="end">
      <Button size="sm" disabled={offset === 0} onClick={() => setOffset((value) => Math.max(0, value - pageSize))}>Previous reviews</Button>
      <Button size="sm" disabled={!page?.hasMore} onClick={() => setOffset((value) => value + pageSize)}>Next reviews</Button>
    </Row>}
  </Stack></Panel>;
}
