import { useMemo, useState } from "react";
import {
  automationEvents, automationKindOf, automationListUrl, qaRunsUrl,
  type AutomationKind, type AutomationRun, type QaOrder, type ReviewOrder,
} from "../api/automations";
import { freshnessOf, useResource } from "../api/resource";
import {
  Banner, Button, DataTable, EmptyState, ErrorBoundary, Freshness, KeyValue, Link, Menu, Mono, PageHeader, Panel, Pill, Stack,
  TabPanel, Tabs, Text, Timestamp, useToast, type DataTableColumn, type MenuItem,
} from "../design-system";
import { navigate, replaceRoute } from "../routes";
import { disableAutomation } from "./automationActions";
import { EnableAutomationDialog, RemoveAutomationDialog, RunNowDialog } from "./AutomationConfirm";
import { LastActivity, LastCheck } from "./AutomationRules";
import {
  automationKindWords, automationTitle, everyWords, forgeWord, repositoryName, reviewFilterWords, reviewModeWords,
  ruleHref, triggerWords, type AutomationTarget,
} from "./automationWords";
import { useCloseOnViewChange, usePageTitle } from "./pageTitle";
import { CodeReviewWizard } from "./CodeReviewWizard";
import { ManualQAWizard } from "./ManualQAWizard";
import { usePageFreshness, useReportFreshness } from "./pageFreshness";
import { ReviewChangeDialog } from "./ReviewChangeDialog";
import { ReviewHistory } from "./ReviewHistory";
import { automationOutcomeWord, automationWord } from "./vocabulary";

type View = "activity" | "settings" | "edit";
type Tab = "activity" | "settings";
type Order = ReviewOrder | QaOrder;
interface OrderList { orders: Order[]; activityUnavailable?: string }

const tabs: readonly { id: Tab; label: string }[] = [
  { id: "activity", label: "Activity" },
  { id: "settings", label: "Settings" },
];

/** Every setting of a rule, read-only; Edit opens the wizard over it. */
function RuleSettings({ kind, order }: { kind: AutomationKind; order: Order }) {
  const review = order as ReviewOrder;
  const caps = review.caps;
  const items = [
    { label: "Name", value: order.name, data: true },
    { label: "Type", value: automationKindWords[kind] },
    { label: "Repository", value: repositoryName(order), data: true },
    { label: "Forge", value: forgeWord(order.forge) },
    { label: "Rig", value: order.rig || "The city's only rig" },
    ...(order.description ? [{ label: "Description", value: order.description }] : []),
    { label: "Trigger", value: kind === "qa" ? "A draft PR/MR becomes ready for review" : "A new or updated PR/MR that matches the filters" },
    { label: "Check", value: everyWords(order.interval) },
    ...(order.timeout ? [{ label: "Check timeout", value: order.timeout, data: true }] : []),
    ...(kind === "review" ? [
      { label: "Findings", value: reviewModeWords(review.mode) },
      { label: "Filters", value: reviewFilterWords(review).join(" · ") || "Any change" },
      ...(review.reviewed_label ? [{ label: "Reviewed label", value: review.reviewed_label, data: true }] : []),
      ...(caps?.max_reviews_per_sweep != null ? [{ label: "Reviews per check", value: caps.max_reviews_per_sweep, data: true }] : []),
      ...(caps?.max_parallel_reviews != null ? [{ label: "Parallel reviews", value: caps.max_parallel_reviews, data: true }] : []),
      ...(caps?.max_inline_comments != null ? [{ label: "Inline comments per review", value: caps.max_inline_comments, data: true }] : []),
      ...(caps?.pause_after_failures != null ? [{ label: "Failures before pausing", value: caps.pause_after_failures, data: true }] : []),
    ] : []),
  ];
  return <Panel title="Settings">
    <Stack>
      <KeyValue items={items} />
      <Text variant="small">Saved as {order.name}.toml in the city's orders/. The CLI shows it with bulletfarm {kind === "qa" ? "qa-order" : "order"} show {order.name}.</Text>
    </Stack>
  </Panel>;
}

const runColumns: readonly DataTableColumn<AutomationRun>[] = [
  { key: "id", label: "Run", render: run => <Link href={`#/runs/${encodeURIComponent(run.id)}`}><Mono>{run.id}</Mono></Link> },
  { key: "change", label: "Change", render: run => run.changeUrl
    ? <Link href={run.changeUrl}>{run.changeNumber ? `#${run.changeNumber}` : "Change"}</Link>
    : run.changeNumber ? `#${run.changeNumber}` : "Not recorded" },
  { key: "outcome", label: "Outcome", render: run => { const word = automationOutcomeWord(run.outcome); return <Pill tone={word.tone}>{word.word}</Pill>; } },
  { key: "startedAt", label: "Started", render: run => <Timestamp value={run.startedAt} /> },
  { key: "finishedAt", label: "Finished", hideBelow: "narrow", render: run => run.finishedAt ? <Timestamp value={run.finishedAt} /> : "—" },
  { key: "summary", label: "Summary", hideBelow: "narrow", render: run => run.summary || "—" },
];

/** The AI Manual QA runs this rule started. */
function QaActivity({ name }: { name: string }) {
  const runs = useResource<{ runs: AutomationRun[] }>(qaRunsUrl(name), { failure: "Could not read this automation's runs.", events: ["run."] });
  useReportFreshness([runs], "runs could not be read");
  return <Stack>
    {runs.error && !runs.data && <Banner tone="bad" detail={runs.error.detail}
      action={<Button size="sm" onClick={runs.refresh}>Retry</Button>}>{runs.error.message}</Banner>}
    {(runs.data || !runs.error) && <DataTable label={`Runs started by ${name}`} density="compact" loading={!runs.data}
      rows={runs.data?.runs ?? []} columns={runColumns}
      empty="This automation has not started AI Manual QA yet. A run starts when an observed draft becomes ready for review." />}
  </Stack>;
}

/**
 * One automation: its last check, last activity and recent runs (Activity) and every
 * setting (Settings), with Edit, Run now, Enable or Disable and Remove in
 * the header.
 */
export function AutomationDetail({ name, view }: { name: string; view: View }) {
  const toast = useToast();
  const kind = automationKindOf(name);
  const list = useResource<OrderList>(kind ? automationListUrl(kind) : "", { failure: "Could not read the automation.", events: automationEvents });
  const { freshness, Provider, report } = usePageFreshness();
  const [dialog, setDialog] = useState<"enable" | "remove" | "run" | "review">();
  const [pending, setPending] = useState(false);
  const order = useMemo(() => list.data?.orders.find(o => o.name === name), [list.data, name]);
  const tab: Tab = view === "settings" ? "settings" : "activity";
  const back = { label: "Automations", href: "#/automations/rules" };
  // Back, Forward or a tab moves to another view: a dialog opened over this one closes with it.
  useCloseOnViewChange(view, () => setDialog(undefined));
  usePageTitle(!kind || (list.data && !order) ? "Automation not found · Automations" : undefined);

  if (!kind) {
    return <EmptyState title="No such automation" action={<Button href="#/automations/rules">Back to Automations</Button>}>
      Automation names start with review- or qa-.
    </EmptyState>;
  }
  if (list.error && !list.data) {
    // Nothing was read: Offline, as on every page whose data could not be read.
    const offline = freshnessOf([list], "the automation could not be read");
    return <Stack gap={5}>
      <PageHeader title={name} titleFace="text" back={back} freshness={offline ? <Freshness {...offline} /> : undefined} />
      <Banner tone="bad" detail={list.error.detail} action={<Button size="sm" onClick={list.refresh}>Retry</Button>}>{list.error.message}</Banner>
    </Stack>;
  }
  if (list.data && !order) {
    return <Stack gap={5}>
      <PageHeader title={name} titleFace="text" back={back} />
      <EmptyState title="Automation not found" action={<Button href="#/automations/rules">Back to Automations</Button>}>
        No {automationKindWords[kind]} automation is named {name}. It may have been removed; its history stays on the History tab.
      </EmptyState>
    </Stack>;
  }
  const target: AutomationTarget | undefined = order ? { kind, order } : undefined;
  const state = order ? automationWord(order.enabled, (order as ReviewOrder).pauseReason) : undefined;
  const panelId = (id: Tab) => `automation-${id}-panel`;
  const closeEdit = () => replaceRoute(`automations/rules/${encodeURIComponent(name)}`);

  async function disable() {
    if (!target) return;
    setPending(true);
    if (await disableAutomation(target, toast)) list.refresh();
    setPending(false);
  }

  const menu: MenuItem[] = [
    ...(kind === "review" ? [{ id: "review", label: "Review a change…", onSelect: () => setDialog("review") }] : []),
    { id: "remove", label: "Remove automation…", tone: "danger" as const, onSelect: () => setDialog("remove") },
  ];
  const actions = target && order ? <>
    <Button href={ruleHref(name, "edit")}>Edit</Button>
    {order.enabled
      ? <Button loading={pending} onClick={() => void disable()}>Disable</Button>
      : <Button onClick={() => setDialog("enable")}>{(order as ReviewOrder).pauseReason ? "Resume…" : "Enable…"}</Button>}
    <Menu label={`More actions for ${automationTitle(target)}`} items={menu} />
    <Button tone="primary" disabled={!order.enabled} onClick={() => setDialog("run")}>Run now…</Button>
  </> : undefined;

  return <Stack gap={5}>
    <PageHeader title={name} titleFace="text" back={back} freshness={freshness} actions={actions}
      status={state ? <Pill tone={state.tone}>{state.word}</Pill> : undefined}
      meta={target ? <Text as="span" variant="small">{automationTitle(target)} · {triggerWords(kind, target.order)}</Text> : undefined} />
    {order && (order as ReviewOrder).pauseReason && !order.enabled && <Banner tone="bad"
      action={<Button size="sm" onClick={() => setDialog("enable")}>Resume…</Button>}>
      Paused after {(order as ReviewOrder).pauseReason}.
    </Banner>}
    {order && !order.enabled && !(order as ReviewOrder).pauseReason && <Text variant="muted">
      This automation is disabled: it does not check {repositoryName(order)} until you enable it. Run now is available once it is enabled.
    </Text>}
    <Tabs label="Automation views" value={tab} items={tabs} panelId={panelId}
      onChange={next => navigate(`automations/rules/${encodeURIComponent(name)}${next === "settings" ? "/settings" : ""}`)} />
    <TabPanel id={panelId(tab)}>
      <Provider value={report}>
        <ErrorBoundary view={tab === "settings" ? "Settings" : "Activity"} resetKey={tab}>
          {!order ? <Text variant="muted">Reading the automation…</Text> : tab === "settings"
            ? <RuleSettings kind={kind} order={order} />
            : <Stack>
              <KeyValue items={[
                { label: "Last check", value: <LastCheck order={order} full /> },
                { label: "Last activity", value: <LastActivity order={order} unavailable={Boolean(list.data?.activityUnavailable)} /> },
                ...(order.lastRunId ? [{ label: "Last run", value: <Link href={`#/runs/${encodeURIComponent(order.lastRunId)}`}>{order.lastRunId}</Link>, data: true }] : []),
                { label: "Checks", value: everyWords(order.interval) },
              ]} />
              {kind === "review" ? <ReviewHistory order={name} /> : <QaActivity name={name} />}
            </Stack>}
        </ErrorBoundary>
      </Provider>
    </TabPanel>
    {target && view === "edit" && kind === "review" && <CodeReviewWizard order={order as ReviewOrder} onClose={closeEdit}
      onSaved={() => { toast.show("ok", `${automationTitle(target)} saved.`); closeEdit(); list.refresh(); }} />}
    {target && view === "edit" && kind === "qa" && <ManualQAWizard order={order as QaOrder} onClose={closeEdit}
      onSaved={() => { toast.show("ok", `${automationTitle(target)} saved.`); closeEdit(); list.refresh(); }} />}
    {target && dialog === "enable" && <EnableAutomationDialog target={target} onClose={() => setDialog(undefined)} onEnabled={list.refresh} />}
    {target && dialog === "run" && <RunNowDialog target={target} onClose={() => setDialog(undefined)} onSwept={list.refresh} />}
    {target && dialog === "remove" && <RemoveAutomationDialog target={target} onClose={() => setDialog(undefined)}
      onRemoved={() => navigate("automations/rules")} />}
    {target && dialog === "review" && <ReviewChangeDialog order={name} repository={repositoryName(target.order)}
      posts={(target.order as ReviewOrder).mode === "post"} onClose={() => setDialog(undefined)} />}
  </Stack>;
}
