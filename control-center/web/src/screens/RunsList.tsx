import { useEffect, useMemo, useState } from "react";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner, Button, DataTable, EmptyState, FilterBar, Freshness, Link, Menu, Mono, PageHeader, Pill, Row, Select, Stack, TabPanel, Tabs,
  Stepper, Text, Timestamp, useToast, type DataTableColumn, type DataTableSort, type MenuItem,
} from "../design-system";
import { AbortRunDialog } from "./AbortRun";
import { checksWord, harvestWord, useHarvestChecks } from "./changeChecks";
import { StartManualQADialog } from "./ManualQA";
import { NewRun } from "./NewRun";
import { AnswerQuestionsDialog } from "./RunQuestions";
import { readRunsView, storeRunsView } from "./runPreferences";
import { openRunsUrl, runEvents } from "./runFeed";
import {
  attentionRank, kindWords, phaseWord, runPhase, runTitle, sourceNote, waitingOwner, type RunKind, type RunPhase,
} from "./runWords";

type Run = components["schemas"]["Run"];

export type ListTab = "needs-you" | "active" | "harvest";
type TypeFilter = "feature" | "qa" | "review";

/** The list's view as it lives in the hash query: #/runs?tab=active&type=feature&q=export&sort=updated:desc */
interface ListView {
  tab?: ListTab;
  type?: TypeFilter;
  state?: string;
  q?: string;
  sort?: DataTableSort;
}

const tabs: readonly ListTab[] = ["needs-you", "active", "harvest"];
const types: readonly TypeFilter[] = ["feature", "qa", "review"];

function parseView(query: string): ListView {
  const params = new URLSearchParams(query);
  const tab = params.get("tab") as ListTab | null;
  const type = params.get("type") as TypeFilter | null;
  const [sortKey, sortDir] = (params.get("sort") ?? "").split(":");
  return {
    tab: tab && tabs.includes(tab) ? tab : undefined,
    type: type && types.includes(type) ? type : undefined,
    state: params.get("state") || undefined,
    q: params.get("q") || undefined,
    sort: sortKey ? { key: sortKey, direction: sortDir === "desc" ? "descending" : "ascending" } : undefined,
  };
}

function formatView(view: ListView): string {
  const params = new URLSearchParams();
  if (view.tab) params.set("tab", view.tab);
  if (view.type) params.set("type", view.type);
  if (view.state) params.set("state", view.state);
  if (view.q) params.set("q", view.q);
  if (view.sort) params.set("sort", `${view.sort.key}:${view.sort.direction === "descending" ? "desc" : "asc"}`);
  return params.toString();
}

/** Tab changes push history; filter changes replace it, so Back does not walk through keystrokes. */
function writeView(view: ListView, push: boolean) {
  const query = formatView(view);
  storeRunsView(query);
  const hash = "#/runs" + (query ? "?" + query : "");
  if (window.location.hash === hash) return;
  if (push) {
    window.location.hash = hash.slice(1);
  } else {
    window.history.replaceState(window.history.state, "", hash);
    window.dispatchEvent(new Event("hashchange"));
  }
}

interface RunRow extends Run {
  phase: RunPhase;
  name: string;
  updated?: string;
}

function toRow(run: Run): RunRow {
  return {
    ...run,
    phase: runPhase(run),
    name: runTitle(run),
    updated: run.nextAction?.lastTransitionAt || run.createdAt || undefined,
  };
}

function runHref(run: Run, tab?: string): string {
  return "#/runs/" + encodeURIComponent(run.id) + (tab ? "/" + tab : "");
}

function time(value: string | undefined): number {
  const at = value ? Date.parse(value) : NaN;
  return Number.isNaN(at) ? 0 : at;
}

/** Reads a run list, again on every run change (or every 15 s while the event stream is down). Off when `url` is empty. */
function useRunFeed(url: string) {
  const feed = useResource<components["schemas"]["RunList"]>(url, { failure: "Could not read the runs.", events: runEvents, remember: true });
  return { runs: feed.data?.runs, error: feed.error?.message ?? "", detail: feed.error?.detail || undefined, lastRead: feed.lastRead, refreshing: feed.refreshing || !(feed.lastRead || feed.error), refresh: feed.refresh };
}

const emptyTabs: Record<ListTab, { title: string; text: string }> = {
  "needs-you": { title: "Nothing needs you", text: "Runs that wait for answers, approval or a gate decision appear here." },
  active: { title: "No runs in progress", text: "Start a feature, AI Manual QA or Code Review run. It appears here while it works." },
  harvest: { title: "No finished runs", text: "Finished Feature, AI Manual QA and Code Review runs appear here with how they ended and their results." },
};

/** Every run, split by who must act: Needs you, Active and Harvest. Tab, filters and sort live in the URL. */
export function RunsList({ query }: { query: string }) {
  const toast = useToast();
  const view = useMemo(() => parseView(query), [query]);
  const [newRunOpen, setNewRunOpen] = useState(false);
  const [dialog, setDialog] = useState<{ kind: "answer" | "abort" | "start-qa"; run: RunRow }>();

  // A bare #/runs brings back the filters and sort the list was last left with.
  useEffect(() => {
    if (query) return;
    const stored = parseView(readRunsView());
    if (!(stored.type || stored.state || stored.q || stored.sort)) return;
    // After this commit, so the router above has started listening for the change.
    const timer = window.setTimeout(() => writeView({ ...stored, tab: undefined }, false), 0);
    return () => window.clearTimeout(timer);
  }, [query]);

  const open = useRunFeed(openRunsUrl);
  // A run whose result is recorded is finished even while its bead is still open
  // (a passed Code Review, a done QA): it belongs to Harvest, not Active.
  const listed = useMemo(() => open.runs?.map(toRow), [open.runs]);
  const openRows = useMemo(() => listed?.filter(row => !phaseWord(row.phase).finished)
    .sort((a, b) => attentionRank(a.phase) - attentionRank(b.phase) || time(b.updated) - time(a.updated)), [listed]);
  const needsYouRows = useMemo(() => openRows?.filter(row => phaseWord(row.phase).needsYou), [openRows]);
  const tab: ListTab = view.tab ?? (needsYouRows && needsYouRows.length > 0 ? "needs-you" : "active");
  const harvest = useRunFeed(tab === "harvest" ? "/api/v1/runs?scope=finished" : "");
  const harvestRows = useMemo(() => {
    if (!harvest.runs) return undefined;
    const closed = harvest.runs.map(toRow);
    const ids = new Set(closed.map(row => row.id));
    const settled = (listed ?? []).filter(row => phaseWord(row.phase).finished && !ids.has(row.id));
    return [...closed, ...settled].sort((a, b) => time(b.updated) - time(a.updated));
  }, [harvest.runs, listed]);
  const feed = tab === "harvest" ? harvest : open;
  const checks = useHarvestChecks(tab === "harvest" && Boolean(harvestRows?.some(row => row.phase === "harvested" && row.publishedHead)));
  // A stopped city or suspended rig holds up every run that waits for Gas City; the server reports it on each.
  const halted = openRows?.find(row => row.nextAction?.halted)?.nextAction?.halted;
  const tabRows = tab === "harvest" ? harvestRows : tab === "needs-you" ? needsYouRows : openRows;

  const filtered = useMemo(() => {
    const needle = (view.q ?? "").trim().toLowerCase();
    return tabRows?.filter(row => (!view.type || row.kind === view.type)
      && (!view.state || row.phase === view.state)
      && (!needle || [row.name, row.title, row.id, row.source].some(value => (value ?? "").toLowerCase().includes(needle))));
  }, [tabRows, view.q, view.type, view.state]);

  const filtering = Boolean(view.type || view.state || view.q);
  const update = (patch: Partial<ListView>, push = false) => writeView({ ...view, tab: view.tab, ...patch }, push);
  const clear = () => update({ type: undefined, state: undefined, q: undefined });

  function copyId(id: string) {
    const failed = () => toast.show("bad", `Could not copy the run id. It is ${id}.`);
    if (!navigator.clipboard) { failed(); return; }
    navigator.clipboard.writeText(id).then(() => toast.show("ok", `Copied run id ${id}.`), failed);
  }

  function action(row: RunRow) {
    if (row.phase === "awaiting_answers") {
      return <Button size="sm" onClick={() => setDialog({ kind: "answer", run: row })}>Answer</Button>;
    }
    if (row.phase === "awaiting_approval") return <Button size="sm" href={runHref(row, "design")}>Review design</Button>;
    if (row.phase === "gate_decision") return <Button size="sm" href={runHref(row, "verification")}>Resolve gate</Button>;
    if (row.phase === "blocked") {
      return <Button size="sm" href={runHref(row, row.kind === "qa" ? "results" : row.kind === "review" ? "findings" : "verification")}>Inspect</Button>;
    }
    return <Button size="sm" href={runHref(row)}>Open</Button>;
  }

  function menu(row: RunRow): MenuItem[] {
    const finished = Boolean(phaseWord(row.phase).finished);
    return [
      { id: "open", label: "Open", onSelect: () => { window.location.hash = runHref(row).slice(1); } },
      { id: "copy", label: "Copy run id", icon: "copy", onSelect: () => copyId(row.id) },
      ...(row.kind === "feature" && finished && row.publishedHead ? [{ id: "qa", label: "Start AI Manual QA…", onSelect: () => setDialog({ kind: "start-qa", run: row }) }] : []),
      ...(!finished && row.status !== "closed" ? [{ id: "abort", label: "Abort run…", tone: "danger" as const, onSelect: () => setDialog({ kind: "abort", run: row }) }] : []),
    ];
  }

  const columns: DataTableColumn<RunRow>[] = [
    { key: "state", label: "State", sortable: true, sortValue: row => attentionRank(row.phase),
      render: row => { const state = harvestWord(row.phase, checks.of(row)?.checksState); return <Pill tone={state.tone}>{state.word}</Pill>; } },
    { key: "name", label: "Run", sortable: true, wrap: "narrow", render: row => <Stack gap={1}>
      <Link href={runHref(row)}>{row.name}</Link>
      <Text variant="small" as="span">
        {kindWords[(row.kind ?? "legacy") as RunKind]} · <Mono>{row.id}</Mono>{sourceNote(row) ? ` · ${sourceNote(row)}` : null}
      </Text>
    </Stack> },
    ...(tab !== "harvest" ? [
      // The run detail's stages, compact; the server derives both the same way.
      { key: "stages", label: "Stage", hideBelow: "narrow" as const, render: (row: RunRow) => row.stages?.length
        ? <Stepper label={`Stages of ${row.name}`} steps={row.stages} density="compact" /> : "—" },
      { key: "waiting", label: "Waiting for", hideBelow: "narrow" as const, wrap: "narrow" as const, render: (row: RunRow) => waitingOwner(row, row.phase) },
    ] : []),
    ...(tab === "harvest" ? [
      // The forge's answer, read beside the list: a run that was not read says so instead of looking passed.
      { key: "checks", label: "Draft checks", render: (row: RunRow) => {
        if (row.phase !== "harvested" || !row.publishedHead) return "—";
        const read = checks.of(row);
        if (!read) return checks.settled ? "Not read" : "Reading";
        const word = checksWord(read.checksState);
        return <Pill tone={word.tone}>{word.word}</Pill>;
      } },
    ] : []),
    { key: "updated", label: tab === "harvest" ? "Finished" : "Updated", sortable: true, ...(tab !== "harvest" ? { hideBelow: "medium" as const } : {}), sortValue: (row: RunRow) => time(row.updated),
      render: (row: RunRow) => row.updated ? <Timestamp value={row.updated} /> : "—" },
    { key: "action", label: "Action", render: row => <Row gap={1} wrap={false}>
      {action(row)}
      <Menu label={`Actions for ${row.name}`} items={menu(row)} size="sm" />
    </Row> },
  ];

  const stateOptions = useMemo(() => {
    const present = [...new Set((tabRows ?? []).map(row => row.phase))];
    return [{ value: "", label: "Any state" }, ...present.map(phase => ({ value: phase, label: phaseWord(phase).word }))];
  }, [tabRows]);

  const counts: Partial<Record<ListTab, number>> = {
    ...(needsYouRows ? { "needs-you": needsYouRows.length } : {}),
    ...(openRows ? { active: openRows.length } : {}),
    ...(harvestRows ? { harvest: harvestRows.length } : {}),
  };
  const empty = emptyTabs[tab];
  const total = tabRows?.length ?? 0;
  const shown = filtered?.length ?? 0;
  const noun = total === 1 ? "run" : "runs";

  return <Stack gap={5}>
    <PageHeader title="Runs"
      freshness={<Freshness state={feed.refreshing ? "refreshing" : feed.error ? (tabRows ? "stale" : "offline") : "live"} at={feed.lastRead}
        reason={feed.error ? "runs could not be read" : undefined} onRefresh={feed.refresh} />}
      actions={<Button tone="primary" icon="plus" onClick={() => setNewRunOpen(true)}>New run</Button>} />
    <Tabs label="Runs by who acts next" value={tab} panelId={id => `runs-${id}-panel`}
      items={tabs.map(id => ({ id, label: id === "needs-you" ? "Needs you" : id === "active" ? "Active" : "Harvest", ...(counts[id] !== undefined ? { count: counts[id] } : {}) }))}
      onChange={next => update({ tab: next, state: undefined }, true)} />
    <TabPanel id={`runs-${tab}-panel`}>
      <Stack>
        {feed.error ? <Banner tone="bad" detail={feed.detail} action={<Button size="sm" onClick={feed.refresh}>Retry</Button>}>
          {tabRows ? "Showing runs as last read. " : ""}{feed.error}
        </Banner> : halted && tab !== "harvest" && <Banner tone="bad" detail={halted.resume} detailLabel="Resume with">
          {halted.message} Runs that wait for Gas City do not advance until it resumes.
        </Banner>}
        {!feed.error && tab === "harvest" && checks.problem && <Banner tone="wait" detail={checks.problem}>
          Some drafts' checks could not be read from the forge, so they are unknown.
        </Banner>}
        {tabRows && total === 0 && !filtering
          ? <EmptyState title={empty.title} action={tab === "active" ? <Button onClick={() => setNewRunOpen(true)}>New run</Button> : undefined}>{empty.text}</EmptyState>
          : (tabRows || !feed.error) && <DataTable label={`${tab === "needs-you" ? "Runs that need you" : tab === "active" ? "Active runs" : "Finished runs"}`}
            density="compact" loading={!tabRows} rows={filtered ?? []} columns={columns}
            rowHref={row => runHref(row)}
            sort={view.sort ?? null} onSortChange={sort => update({ sort: sort ?? undefined })}
            empty="No runs match these filters." emptyAction={filtering ? <Button size="sm" onClick={clear}>Clear filters</Button> : undefined}
            toolbar={<FilterBar search={{ value: view.q ?? "", onChange: q => update({ q: q || undefined }), placeholder: "Title, id or source", label: "Search runs" }}
              summary={tabRows ? (filtering ? `${shown} of ${total} ${noun}` : `${total} ${noun}`) : "Reading the runs from Gas City"}
              onClear={filtering ? clear : undefined}>
              <Select label="Type" value={view.type ?? ""} onChange={type => update({ type: (type || undefined) as TypeFilter | undefined })}
                options={[{ value: "", label: "All types" }, ...types.map(type => ({ value: type, label: kindWords[type] }))]} />
              <Select label="State" value={view.state ?? ""} onChange={state => update({ state: state || undefined })} options={stateOptions} />
            </FilterBar>} />}
      </Stack>
    </TabPanel>
    {newRunOpen && <NewRun onClose={() => setNewRunOpen(false)} onStarted={runId => {
      setNewRunOpen(false);
      window.location.hash = "/runs/" + encodeURIComponent(runId);
    }} />}
    {dialog?.kind === "answer" && <AnswerQuestionsDialog run={dialog.run.id} onClose={() => setDialog(undefined)} onAnswered={open.refresh} />}
    {dialog?.kind === "abort" && <AbortRunDialog id={dialog.run.id} title={dialog.run.name} onClose={() => setDialog(undefined)} onAborted={open.refresh} />}
    {dialog?.kind === "start-qa" && <StartManualQADialog run={dialog.run.id} title={dialog.run.name} onClose={() => setDialog(undefined)} onStarted={open.refresh} />}
  </Stack>;
}
