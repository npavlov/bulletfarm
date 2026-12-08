import { useMemo } from "react";
import type { components } from "../api/schema";
import { useResource } from "../api/resource";
import { Banner, Button, DataTable, FilterBar, Link, Mono, Pill, SegmentedControl, Stack, Text, type DataTableColumn } from "../design-system";
import { replaceQuery } from "../routes";
import { useReportFreshness } from "./pageFreshness";
import { triggerWord } from "./vocabulary";

type Order = components["schemas"]["Order"];
type Owner = "automation" | "city" | "all";

interface ScheduleRow extends Order {
  id: string;
  owner: "automation" | "city";
}

/** Code Review and AI Manual QA rules are saved as review-* and qa-* orders; the rest belong to the city's packs. */
function ownerOf(order: Order): "automation" | "city" {
  return /^(review|qa)-/.test(order.name) ? "automation" : "city";
}

function when(order: Order): string {
  return order.schedule || (order.interval ? `every ${order.interval}` : "") || order.on || triggerWord(order.trigger);
}

/**
 * Automations › Schedule: every gc order in the city, read-only. Rules made in
 * this panel are marked Automation and link to the Rules tab; the rest is
 * city maintenance from the packs, hidden until asked for.
 */
export function AutomationSchedule({ query }: { query: string }) {
  const owner = (new URLSearchParams(query).get("owner") as Owner | null) ?? "automation";
  const orders = useResource<components["schemas"]["OrderList"]>("/api/v1/orders", { failure: "Could not read the city's schedule.", events: ["order."] });
  useReportFreshness([orders], "schedule could not be read");
  const rows = useMemo(() => (orders.data?.orders ?? []).map(order => ({ ...order, id: order.scopedName, owner: ownerOf(order) })), [orders.data]);
  const shown = rows.filter(row => owner === "all" || row.owner === owner);
  const columns: DataTableColumn<ScheduleRow>[] = [
    { key: "scopedName", label: "gc order", sortable: true, render: row => <Stack gap={1}>
      <Mono>{row.scopedName}</Mono>
      {row.description && <Text as="span" variant="small">{row.description}</Text>}
    </Stack> },
    { key: "owner", label: "Owner", sortable: true, render: row => row.owner === "automation"
      ? <Link href={`#/automations/rules/${encodeURIComponent(row.name)}`}>Automation</Link>
      : "City" },
    { key: "trigger", label: "Runs", render: row => when(row) },
    { key: "enabled", label: "State", sortable: true, sortValue: row => (row.enabled ? 0 : 1),
      render: row => <Pill tone={row.enabled ? "ok" : "idle"}>{row.enabled ? "Enabled" : "Disabled"}</Pill> },
  ];
  return <Stack>
    {orders.error && !orders.data && <Banner tone="bad" detail={orders.error.detail}
      action={<Button size="sm" onClick={orders.refresh}>Retry</Button>}>{orders.error.message}</Banner>}
    {(orders.data || !orders.error) && <DataTable label="Scheduled gc orders" density="compact" loading={!orders.data} rows={shown} columns={columns}
      defaultSort={{ key: "scopedName", direction: "ascending" }}
      empty={owner === "automation" ? "No automations are scheduled. Rules you create appear here as gc orders." : "No orders are scheduled in this city."}
      toolbar={<FilterBar summary={orders.data ? `${shown.length} of ${rows.length} orders` : undefined}>
        <SegmentedControl label="Owner" value={owner} onChange={value => replaceQuery("automations/schedule", { owner: value === "automation" ? undefined : value })}
          options={[{ value: "automation", label: "Automations" }, { value: "city", label: "City" }, { value: "all", label: "All" }]} />
      </FilterBar>} />}
  </Stack>;
}
