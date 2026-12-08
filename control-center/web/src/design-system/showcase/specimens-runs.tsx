/*
 * Specimens for Text, FilterBar, Timestamp and Freshness, the pieces the runs
 * list and run view are built from. Example data only: an invented storefront.
 */
import { useState } from "react";
import { FilterBar } from "../FilterBar";
import { Freshness } from "../Freshness";
import { Select } from "../Select";
import { Stack } from "../Stack";
import { Text } from "../Text";
import { Timestamp } from "../Timestamp";
import type { Specimen } from "./specimens";

const now = new Date("2026-12-08T14:02:31");
const minutesAgo = (minutes: number) => new Date(now.getTime() - minutes * 60_000);

function FilterDemo() {
  const [q, setQ] = useState("checkout");
  const [type, setType] = useState("feature");
  const filtering = Boolean(q || type);
  return (
    <FilterBar
      search={{ value: q, onChange: setQ, placeholder: "Title, id or source", label: "Search runs" }}
      summary={filtering ? "3 of 37 runs" : "37 runs"}
      onClear={filtering ? () => { setQ(""); setType(""); } : undefined}
    >
      <Select
        label="Type"
        value={type}
        onChange={setType}
        options={[
          { value: "", label: "All types" },
          { value: "feature", label: "Feature" },
          { value: "qa", label: "AI Manual QA" },
          { value: "review", label: "Code Review" },
        ]}
      />
    </FilterBar>
  );
}

export const runsSpecimens: Specimen[] = [
  {
    name: "Text",
    note: "Prose in the text face: body, muted and small. Screens use it instead of a raw paragraph.",
    render: () => (
      <Stack gap={2}>
        <Text>Approving starts implementation on five units and spends tokens on the hands.</Text>
        <Text variant="muted">The Architect writes design.md in the spec folder once planning starts.</Text>
        <Text variant="small">Feature · Full · storefront-a91 · specs/checkout-coupons</Text>
      </Stack>
    ),
  },
  {
    name: "FilterBar",
    note: "Search, filter controls, the result count and Clear filters, above a table. Wraps on a phone.",
    render: () => <FilterDemo />,
  },
  {
    name: "Timestamp",
    note: "Relative words with the absolute time in a tooltip and the <time> element. Focus it to read the full time.",
    render: () => (
      <Stack gap={2}>
        <Timestamp value={minutesAgo(0)} now={now} />
        <Timestamp value={minutesAgo(4)} now={now} />
        <Timestamp value={minutesAgo(180)} now={now} />
        <Timestamp value={minutesAgo(60 * 24 * 3)} now={now} />
      </Stack>
    ),
  },
  {
    name: "Freshness",
    note: "Live, refreshing, stale and offline, with the page's one Refresh now. Stale data stays on screen.",
    render: () => (
      <Stack gap={2}>
        <Freshness state="live" at={now} onRefresh={() => undefined} />
        <Freshness state="refreshing" at={now} onRefresh={() => undefined} />
        <Freshness state="stale" at={minutesAgo(1)} reason="gc unreachable" onRefresh={() => undefined} />
        <Freshness state="offline" reason="runs could not be read" />
      </Stack>
    ),
  },
];
