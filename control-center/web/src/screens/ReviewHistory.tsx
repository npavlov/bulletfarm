import { useMemo, useState } from "react";
import type { components, operations } from "../api/schema";
import { useResource } from "../api/resource";
import {
  Banner, Button, DataTable, FilterBar, Link, Pill, Row, Select, Stack, Text, Timestamp, type DataTableColumn,
} from "../design-system";
import { formatCost, formatTokens } from "./format";
import { useReportFreshness } from "./pageFreshness";
import { reviewVerdictWord } from "./vocabulary";

type Entry = components["schemas"]["ReviewHistoryEntry"];
type Page = operations["listReviewHistory"]["responses"][200]["content"]["application/json"];
const pageSize = 50;

function validTime(value?: string): boolean {
  return Boolean(value) && !Number.isNaN(Date.parse(value as string));
}

const columns: readonly DataTableColumn<Entry>[] = [
  { key: "repository", label: "Change", render: r => {
    const title = r.repository + (r.forge === "gitlab" ? " !" : " #") + r.changeNumber;
    return <Stack gap={1}>
      {r.url ? <Link href={r.url}>{title}</Link> : <Text as="span">{title}</Text>}
      <Text as="span" variant="small">{r.orderName}</Text>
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

/** Automations › History: completed Code Review reviews, most recent first, a page at a time. */
export function ReviewHistory() {
  const [offset, setOffset] = useState(0);
  const [rule, setRule] = useState("");
  const page = useResource<Page>(`/api/v1/review-history?limit=${pageSize}&offset=${offset}`, { failure: "Could not read the review history." });
  useReportFreshness([page], "history could not be read");
  const reviews = page.data?.reviews;
  const rules = useMemo(() => [...new Set((reviews ?? []).map(r => r.orderName))].sort(), [reviews]);
  const shown = useMemo(() => (reviews ?? []).filter(r => !rule || r.orderName === rule), [reviews, rule]);
  return <Stack>
    {page.error && !page.data && <Banner tone="bad" detail={page.error.detail}
      action={<Button size="sm" onClick={page.refresh}>Retry</Button>}>{page.error.message}</Banner>}
    {(page.data || !page.error) && <DataTable label="Completed Code Review reviews" density="compact" columns={columns}
      rows={shown} loading={!page.data} empty={rule ? "No reviews by this rule on this page." : "No completed reviews."}
      emptyAction={rule ? <Button size="sm" onClick={() => setRule("")}>Clear filters</Button> : undefined}
      toolbar={rules.length > 1 || rule ? <FilterBar summary={`${shown.length} of ${reviews?.length ?? 0} reviews on this page`}
        onClear={rule ? () => setRule("") : undefined}>
        <Select label="Rule" value={rule} onChange={setRule}
          options={[{ value: "", label: "All rules" }, ...rules.map(name => ({ value: name, label: name }))]} />
      </FilterBar> : undefined} />}
    {(offset > 0 || page.data?.hasMore) && <Row justify="end">
      <Button size="sm" disabled={offset === 0} onClick={() => setOffset(value => Math.max(0, value - pageSize))}>Previous reviews</Button>
      <Button size="sm" disabled={!page.data?.hasMore} onClick={() => setOffset(value => value + pageSize)}>Next reviews</Button>
    </Row>}
  </Stack>;
}
