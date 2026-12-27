import { useMemo, useState } from "react";
import {
  automationEvents, qaOrdersUrl, reviewOrdersUrl, type AutomationKind, type QaOrder, type ReviewOrder,
} from "../api/automations";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner, Button, DataTable, EmptyState, FilterBar, Link, Menu, Pill, Row, Select, Stack, Switch, Text, Timestamp, useToast,
  type DataTableColumn, type MenuItem,
} from "../design-system";
import { replaceQuery } from "../routes";
import { disableAutomation } from "./automationActions";
import { EnableAutomationDialog, RemoveAutomationDialog, RunNowDialog } from "./AutomationConfirm";
import {
  automationKindWords, automationTitle, forgeWord, repositoryName, reviewModeWords, ruleHref, triggerWords, type AutomationTarget,
} from "./automationWords";
import { CodeReviewWizard } from "./CodeReviewWizard";
import { ManualQAWizard } from "./ManualQAWizard";
import { useReportFreshness } from "./pageFreshness";
import { ReviewChangeDialog } from "./ReviewChangeDialog";
import { automationCheckWord, automationOutcomeWord, automationWord } from "./vocabulary";

type StateFilter = "enabled" | "disabled" | "paused";
type CityHalt = components["schemas"]["CityHalt"];

interface RuleRow extends AutomationTarget {
  id: string;
  repo: string;
  state: StateFilter;
}

interface View {
  type?: AutomationKind;
  state?: StateFilter;
  q?: string;
}

function parseView(query: string): View {
  const params = new URLSearchParams(query);
  const type = params.get("type");
  const state = params.get("state");
  return {
    type: type === "review" || type === "qa" ? type : undefined,
    state: state === "enabled" || state === "disabled" || state === "paused" ? state : undefined,
    q: params.get("q") || undefined,
  };
}

function toRow(kind: AutomationKind, order: ReviewOrder | QaOrder): RuleRow {
  const paused = kind === "review" && !order.enabled && Boolean((order as ReviewOrder).pauseReason);
  return {
    id: `${kind}:${order.name}`, kind, order, repo: repositoryName(order),
    state: paused ? "paused" : order.enabled ? "enabled" : "disabled",
  };
}

/**
 * When a rule last started a run and how that went, "Unavailable" when the beads could not be read.
 * Activity is the runs it started; LastCheck says when it last looked, also when it started nothing.
 */
export function LastActivity({ order, unavailable }: { order: ReviewOrder | QaOrder; unavailable?: boolean }) {
  if (!order.lastActivityAt) return <Text as="span" variant="small">{unavailable ? "Unavailable" : "No run started"}</Text>;
  const outcome = automationOutcomeWord(order.lastOutcome ?? "");
  return <Row gap={2} wrap={false}>
    <Pill tone={outcome.tone}>{outcome.word}</Pill>
    <Timestamp value={order.lastActivityAt} />
  </Row>;
}

/** A table cell holds one sentence; the rule's page shows all of it. */
const shorten = (message: string) => message.length > 140 ? `${message.slice(0, 139).trimEnd()}…` : message;

/** When a rule last checked its repository, scheduled or Run now, and what came of it. `full` is for the rule's own page. */
export function LastCheck({ order, full = false }: { order: ReviewOrder | QaOrder; full?: boolean }) {
  const check = order.lastCheck;
  if (!check) return <Text as="span" variant="small">No check recorded</Text>;
  const word = automationCheckWord(check);
  const when = <Timestamp value={check.finishedAt ?? check.startedAt} />;
  if (!full) {
    if (check.result === "running") return <Text as="span" variant="small">Checking since {when}</Text>;
    if (word.tone === "bad") return <Text as="span" variant="small">{word.word} {when}: {shorten(check.message)}</Text>;
    return <Text as="span" variant="small">Checked {when}: {word.word.toLowerCase()}</Text>;
  }
  return <Stack gap={1}>
    <Row gap={2}>
      <Pill tone={word.tone}>{word.word}</Pill>
      {when}
      <Text as="span" variant="small">{check.trigger === "run_now" ? "Run now" : "On its interval"}</Text>
    </Row>
    <Text as="span" variant="small">{check.message}</Text>
  </Stack>;
}

/** What the page asks the Rules tab to open: a creation wizard from its address. */
export type RulesDialog = "new-review" | "new-qa" | undefined;

/**
 * Automations › Rules: every Code Review and AI Manual QA rule in one table,
 * with filters in the address, the enable switch (which confirms), and a row
 * menu for Review a change, Edit and Remove.
 */
export function AutomationRules({ query, dialog, onCloseDialog, onNew }: {
  query: string;
  dialog?: RulesDialog;
  onCloseDialog: () => void;
  onNew: () => void;
}) {
  const toast = useToast();
  const view = useMemo(() => parseView(query), [query]);
  const review = useResource<{ orders: ReviewOrder[]; activityUnavailable?: string; halted?: CityHalt }>(reviewOrdersUrl,
    { failure: "Could not read the Code Review automations.", events: automationEvents });
  const qa = useResource<{ orders: QaOrder[]; activityUnavailable?: string; halted?: CityHalt }>(qaOrdersUrl,
    { failure: "Could not read the AI Manual QA automations.", events: automationEvents });
  useReportFreshness([review, qa], "automations could not be read");
  const [editing, setEditing] = useState<AutomationTarget>();
  const [enabling, setEnabling] = useState<AutomationTarget>();
  const [removing, setRemoving] = useState<AutomationTarget>();
  const [reviewing, setReviewing] = useState<AutomationTarget>();
  const [running, setRunning] = useState<AutomationTarget>();
  const [pending, setPending] = useState<string>();

  const loaded = review.data !== undefined || qa.data !== undefined;
  const rows = useMemo(() => [
    ...(review.data?.orders ?? []).map(order => toRow("review", order)),
    ...(qa.data?.orders ?? []).map(order => toRow("qa", order)),
  ], [review.data, qa.data]);
  const filtered = useMemo(() => {
    const needle = (view.q ?? "").trim().toLowerCase();
    return rows.filter(row => (!view.type || row.kind === view.type) && (!view.state || row.state === view.state)
      && (!needle || [row.repo, row.order.name, row.order.description ?? ""].some(value => value.toLowerCase().includes(needle))));
  }, [rows, view]);
  const paused = rows.filter(row => row.state === "paused");
  // A stopped city or suspended rig runs no automation, enabled or not.
  const halted = review.data?.halted ?? qa.data?.halted;
  const filtering = Boolean(view.type || view.state || view.q);
  const update = (patch: View) => replaceQuery("automations/rules", { ...view, ...patch });
  const clear = () => replaceQuery("automations/rules", {});
  const refresh = () => { review.refresh(); qa.refresh(); };

  async function toggle(row: RuleRow, on: boolean) {
    if (on) { setEnabling(row); return; }
    setPending(row.id);
    if (await disableAutomation(row, toast)) refresh();
    setPending(undefined);
  }

  function menu(row: RuleRow): MenuItem[] {
    return [
      { id: "run", label: row.order.enabled ? "Run now…" : "Run now… (enable it first)", disabled: !row.order.enabled, onSelect: () => setRunning(row) },
      ...(row.kind === "review" ? [{ id: "review", label: "Review a change…", onSelect: () => setReviewing(row) }] : []),
      { id: "edit", label: "Edit…", onSelect: () => setEditing(row) },
      { id: "remove", label: "Remove automation…", tone: "danger" as const, onSelect: () => setRemoving(row) },
    ];
  }

  const columns: DataTableColumn<RuleRow>[] = [
    { key: "kind", label: "Type", sortable: true, sortValue: row => automationKindWords[row.kind],
      render: row => automationKindWords[row.kind] },
    { key: "repo", label: "Repository", sortable: true, render: row => <Stack gap={1}>
      <Link href={ruleHref(row.order.name)}>{row.repo}</Link>
      <Text as="span" variant="small">
        {[forgeWord(row.order.forge), row.order.name, ...(row.kind === "review" ? [reviewModeWords((row.order as ReviewOrder).mode)] : [])].join(" · ")}
      </Text>
      {row.order.problem && <Text as="span" variant="small">Cannot run: {row.order.problem}</Text>}
    </Stack> },
    { key: "trigger", label: "Trigger", hideBelow: "narrow", render: row => <Text as="span" variant="small">{triggerWords(row.kind, row.order)}</Text> },
    { key: "state", label: "Enabled", sortable: true, render: row => {
      const state = automationWord(row.order.enabled, (row.order as ReviewOrder).pauseReason);
      return <Row gap={2} wrap={false}>
        <Switch label="" accessibleLabel={`Enabled: ${automationTitle(row)}`} checked={row.order.enabled}
          stateWords={{ on: "On", off: "Off" }} disabled={pending === row.id} onChange={on => void toggle(row, on)} />
        {row.state === "paused" && <Pill tone={state.tone}>{state.word}</Pill>}
        {row.order.problem && <Pill tone="bad">Cannot run</Pill>}
        {row.state !== "paused" && !row.order.problem && row.order.enabled && halted && <Pill tone="bad">Not running</Pill>}
      </Row>;
    } },
    { key: "last", label: "Last activity", sortable: true, hideBelow: "narrow", wrap: true,
      sortValue: row => (row.order.lastActivityAt ? Date.parse(row.order.lastActivityAt) : 0),
      render: row => <Stack gap={1}>
        <LastActivity order={row.order} unavailable={Boolean((row.kind === "review" ? review : qa).data?.activityUnavailable)} />
        <LastCheck order={row.order} />
      </Stack> },
    { key: "actions", label: "Actions", render: row => <Menu label={`Actions for ${automationTitle(row)}`} items={menu(row)} size="sm" /> },
  ];

  const pauseBanner = paused.length === 1 && paused[0]
    ? <Banner tone="bad" action={<Button size="sm" onClick={() => setEnabling(paused[0])}>Resume…</Button>}
      detail={`bulletfarm order enable ${paused[0].order.name}`} detailLabel="CLI equivalent">
      {automationTitle(paused[0])} is paused after {(paused[0].order as ReviewOrder).pauseReason}.
    </Banner>
    : paused.length > 1
      ? <Banner tone="bad" action={view.state !== "paused" ? <Button size="sm" onClick={() => update({ state: "paused" })}>Show paused</Button> : undefined}>
        {paused.length} Code Review automations are paused after repeated failures.
      </Banner>
      : null;

  const failure = [review, qa].find(resource => resource.error && resource.data === undefined)?.error;

  return <Stack>
    {failure ? <Banner tone="bad" detail={failure.detail} action={<Button size="sm" onClick={refresh}>Retry</Button>}>{failure.message}</Banner>
      : halted && rows.some(row => row.order.enabled) ? <Banner tone="bad" detail={halted.resume} detailLabel="Resume with">
        {halted.message} Enabled automations do not run until it resumes.
      </Banner> : pauseBanner}
    {loaded && rows.length === 0 && !failure
      ? <EmptyState title="No automations" icon="witness" action={<Button onClick={onNew}>New automation</Button>}>
        Automations review pull and merge requests, or run AI Manual QA when a draft becomes ready for review.
      </EmptyState>
      : (loaded || !failure) && <DataTable label="Automation rules" density="compact" loading={!loaded} rows={filtered} columns={columns}
        empty="No rules match these filters." emptyAction={filtering ? <Button size="sm" onClick={clear}>Clear filters</Button> : undefined}
        toolbar={<FilterBar search={{ value: view.q ?? "", onChange: q => update({ q: q || undefined }), placeholder: "Repository or name", label: "Search automations" }}
          summary={loaded ? (filtering ? `${filtered.length} of ${rows.length} rules` : `${rows.length} ${rows.length === 1 ? "rule" : "rules"}`) : undefined}
          onClear={filtering ? clear : undefined}>
          <Select label="Type" value={view.type ?? ""} onChange={type => update({ type: (type || undefined) as AutomationKind | undefined })}
            options={[{ value: "", label: "All types" }, { value: "review", label: "Code Review" }, { value: "qa", label: "AI Manual QA" }]} />
          <Select label="State" value={view.state ?? ""} onChange={state => update({ state: (state || undefined) as StateFilter | undefined })}
            options={[{ value: "", label: "Any state" }, { value: "enabled", label: "Enabled" }, { value: "disabled", label: "Disabled" }, { value: "paused", label: "Paused" }]} />
        </FilterBar>} />}
    {dialog === "new-review" && <CodeReviewWizard onClose={onCloseDialog} onSaved={(name, settings, enable) => {
      toast.show("ok", `Code Review automation ${name} created, disabled.`);
      onCloseDialog();
      refresh();
      if (enable) setEnabling({ kind: "review", order: { ...settings, name, enabled: false } });
    }} />}
    {dialog === "new-qa" && <ManualQAWizard onClose={onCloseDialog} onSaved={(name, settings, enable) => {
      toast.show("ok", `AI Manual QA automation ${name} created, disabled.`);
      onCloseDialog();
      refresh();
      if (enable) setEnabling({ kind: "qa", order: { ...settings, name, enabled: false } });
    }} />}
    {editing?.kind === "review" && <CodeReviewWizard order={editing.order as ReviewOrder} onClose={() => setEditing(undefined)}
      onSaved={() => { toast.show("ok", `${automationTitle(editing)} saved.`); setEditing(undefined); refresh(); }} />}
    {editing?.kind === "qa" && <ManualQAWizard order={editing.order} onClose={() => setEditing(undefined)}
      onSaved={() => { toast.show("ok", `${automationTitle(editing)} saved.`); setEditing(undefined); refresh(); }} />}
    {enabling && <EnableAutomationDialog target={enabling} onClose={() => setEnabling(undefined)} onEnabled={refresh} />}
    {removing && <RemoveAutomationDialog target={removing} onClose={() => setRemoving(undefined)} onRemoved={refresh} />}
    {running && <RunNowDialog target={running} onClose={() => setRunning(undefined)} onSwept={refresh} />}
    {reviewing && <ReviewChangeDialog order={reviewing.order.name} repository={repositoryName(reviewing.order)}
      posts={(reviewing.order as ReviewOrder).mode === "post"} onClose={() => setReviewing(undefined)} />}
  </Stack>;
}
