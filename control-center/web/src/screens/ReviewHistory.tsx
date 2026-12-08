import { useMemo, useState } from "react";
import { reviewOrdersUrl, type ReviewOrder } from "../api/automations";
import type { components, operations } from "../api/schema";
import { useResource } from "../api/resource";
import {
  Banner, Button, DataTable, FilterBar, Link, Pill, Row, Select, Stack, Text, Timestamp, type DataTableColumn,
} from "../design-system";
import { replaceQuery } from "../routes";
import { formatCost, formatTokens } from "./format";
import { useReportFreshness } from "./pageFreshness";
import { reviewVerdictWord } from "./vocabulary";

type Entry = components["schemas"]["ReviewHistoryEntry"];
type Page = operations["listReviewHistory"]["responses"][200]["content"]["application/json"];
const pageSize = 50;

function validTime(value?: string): boolean {
  return Boolean(value) && !Number.isNaN(Date.parse(value as string));
}

function columns(byRule: boolean): DataTableColumn<Entry>[] {
  return [
    { key: "repository", label: "Change", render: r => {
      const title = r.repository + (r.forge === "gitlab" ? " !" : " #") + r.changeNumber;
      return <Stack gap={1}>
        {r.url ? <Link href={r.url}>{title}</Link> : <Text as="span">{title}</Text>}
        {!byRule && <Text as="span" variant="small">{r.orderName}</Text>}
      </Stack>;
    } },
    { key: "reviewedAt", label: "Reviewed", render: r => validTime(r.reviewedAt) ? <Timestamp value={r.reviewedAt as string} /> : "Unknown" },
    { key: "verdict", label: "Verdict", render: r => { const v = reviewVerdictWord(r.verdict); return <Pill tone={v.tone}>{v.word}</Pill>; } },
    { key: "lanes", label: "Lanes", hideBelow: "narrow", render: r => r.lanes.join(", ") || "Unrecorded" },
    { key: "findingsCount", label: "Findings", numeric: true },
    { key: "posted", label: "Posting", render: r => r.posted ? "Posted" : r.verdict === "fail" || r.verdict === "cancel" ? "Not posted" : "Report only" },
    { key: "tokens", label: "Tokens", numeric: true, render: r => r.tokens == null ? "Unrecorded" : formatTokens(r.tokens) },
    { key: "costMicrousd", label: "Cost", numeric: true, render: r => formatCost(r.costMicrousd) },
  ];
}

function historyUrl(rule: string, offset: number): string {
  return `/api/v1/review-history?limit=${pageSize}&offset=${offset}${rule ? `&order=${encodeURIComponent(rule)}` : ""}`;
}

/**
 * Completed Code Review reviews, most recent first, a page at a time. On
 * Automations › History the rule filter lives in the address (?rule=) and is
 * applied by the server; a rule's own page passes `order` and shows no filter.
 */
export function ReviewHistory({ query = "", order }: { query?: string; order?: string }) {
  const [offset, setOffset] = useState(0);
  const chosen = order ?? new URLSearchParams(query).get("rule") ?? "";
  const rule = /^review-[a-z0-9-]+$/.test(chosen) ? chosen : "";
  const [pageRule, setPageRule] = useState(rule);
  // Another rule starts from the first page.
  if (pageRule !== rule) {
    setPageRule(rule);
    setOffset(0);
  }
  const page = useResource<Page>(historyUrl(rule, rule === pageRule ? offset : 0),
    { failure: "Could not read the review history.", events: ["run."] });
  const orders = useResource<{ orders: ReviewOrder[] }>(order ? "" : reviewOrdersUrl, { failure: "Could not read the Code Review automations." });
  useReportFreshness([page], "history could not be read");
  const reviews = page.data?.reviews;
  // Rules that exist, the one chosen, and any removed rule still in this page.
  const rules = useMemo(() => [...new Set([
    ...(orders.data?.orders ?? []).map(o => o.name), ...(reviews ?? []).map(r => r.orderName), ...(rule ? [rule] : []),
  ].filter(Boolean))].sort(), [orders.data, reviews, rule]);
  const setRule = (value: string) => replaceQuery("automations/history", { rule: value || undefined });
  const filterBar = !order && (rules.length > 1 || rule)
    ? <FilterBar summary={reviews ? `${reviews.length} ${reviews.length === 1 ? "review" : "reviews"}${page.data?.hasMore ? " on this page" : ""}` : undefined}
      onClear={rule ? () => setRule("") : undefined}>
      <Select label="Rule" value={rule} onChange={setRule}
        options={[{ value: "", label: "All rules" }, ...rules.map(name => ({ value: name, label: name }))]} />
    </FilterBar>
    : undefined;
  return <Stack>
    {page.error && !page.data && <Banner tone="bad" detail={page.error.detail}
      action={<Button size="sm" onClick={page.refresh}>Retry</Button>}>{page.error.message}</Banner>}
    {(page.data || !page.error) && <DataTable label={order ? `Reviews by ${order}` : "Completed Code Review reviews"} density="compact"
      columns={columns(Boolean(order))} rows={reviews ?? []} loading={!page.data}
      empty={order ? "This automation has not completed a review yet." : rule ? "No reviews by this rule." : "No completed reviews."}
      emptyAction={rule && !order ? <Button size="sm" onClick={() => setRule("")}>Clear filters</Button> : undefined}
      toolbar={filterBar} />}
    {(offset > 0 || page.data?.hasMore) && <Row justify="end">
      <Button size="sm" disabled={offset === 0} onClick={() => setOffset(value => Math.max(0, value - pageSize))}>Previous reviews</Button>
      <Button size="sm" disabled={!page.data?.hasMore} onClick={() => setOffset(value => value + pageSize)}>Next reviews</Button>
    </Row>}
  </Stack>;
}
