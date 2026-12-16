import { useEffect, useRef, useState } from "react";
import type { operations } from "../api/schema";
import { problem, request, requestJSON } from "../api/client";
import { freshnessOf, useResource, type Resource } from "../api/resource";
import {
  Banner, Button, ConfirmDialog, DataTable, Divider, ErrorBoundary, Freshness, Grid, KeyValue, type KeyValueItem,
  Mono, PageHeader, Panel, Pill, Row, Skeleton, Stack, Stat, TabPanel, Tabs, Text, Timestamp, useToast,
} from "../design-system";
import { navigate } from "../routes";
import { healthTabLabels, type HealthTab } from "./areaTabs";
import { CityPack } from "./CityPack";
import { formatByteDelta, formatBytes, plural } from "./format";
import { checkWord, healthWord, readinessWord } from "./vocabulary";

type HealthRead = operations["getHealth"]["responses"][200]["content"]["application/json"];
type StorageHealth = HealthRead["storage"];
type StorageGrowth = StorageHealth["database"]["growth"];
type Artifact = StorageHealth["artifacts"]["groups"][number];
type Trees = operations["listStaleWorktrees"]["responses"][200]["content"]["application/json"];
type Tree = Trees["worktrees"][number];
type Backup = operations["backUpDatabase"]["responses"][201]["content"]["application/json"];
type Readiness = operations["getReadiness"]["responses"][200]["content"]["application/json"];
type ReadinessSource = Readiness["sources"][number];


const healthPath = "/api/v1/health";
const root = "/api/v1/maintenance";
const treePath = root + "/stale-worktrees";
const readinessPath = "/api/v1/readiness";
/** How often a run of the checks is read while it is in progress. */
const followInterval = 1_000;

function formatDelta(growth: StorageGrowth): string {
  if (!growth.available || growth.deltaBytes === undefined) return "Not available";
  return formatByteDelta(growth.deltaBytes);
}

function formatDate(value: string): string {
  return new Date(value).toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short" });
}

function growthNote(growth: StorageGrowth): string {
  if (!growth.available || !growth.from || !growth.to) return growth.detail;
  return `${growth.samples} samples · ${formatDate(growth.from)} to ${formatDate(growth.to)}`;
}

function StatePill({ status }: { status: string }) {
  const state = healthWord(status);
  return <Pill tone={state.tone}>{state.word}</Pill>;
}

function Database({ storage }: { storage: StorageHealth }) {
  const database = storage.database;
  return <Panel title="Database">
    <Stack>
      {database.status === "unavailable" ? <Banner tone="bad">{database.detail || "Database storage is unavailable."}</Banner> : <>
        {database.status === "degraded" && <Banner tone="wait">{database.detail || "Some database measurements are unavailable."}</Banner>}
        <KeyValue items={[
          { label: "Main database", value: formatBytes(database.mainBytes), data: true },
          { label: "Write-ahead log", value: formatBytes(database.walBytes), data: true },
          { label: "Journal mode", value: database.journalMode || "Unknown", data: true },
          { label: "Schema version", value: database.schemaVersion, data: true },
          { label: "Growth window", value: growthNote(database.growth) },
        ]} />
        <Divider />
        {database.objectsStatus === "unavailable" ? <Text variant="muted">
          {database.objectsDetail || "This SQLite driver does not provide table and index sizes."}
        </Text> : <DataTable
          label="SQLite table and index storage"
          density="compact"
          columns={[
            { key: "name", label: "Object", sortable: true },
            { key: "kind", label: "Kind", sortable: true },
            { key: "sizeBytes", label: "Allocated", numeric: true, sortable: true, render: row => formatBytes(row.sizeBytes) },
          ]}
          rows={database.objects.map(object => ({ ...object, id: `${object.kind}:${object.name}` }))}
          defaultSort={{ key: "sizeBytes", direction: "descending" }}
          empty="No table or index allocations were reported."
        />}
      </>}
    </Stack>
  </Panel>;
}

function Artifacts({ storage }: { storage: StorageHealth }) {
  const unavailable = storage.artifacts.groups.filter(group => group.status === "unavailable");
  return <Panel title="Artifacts">
    <Stack>
      {storage.artifacts.status === "unavailable" && <Banner tone="bad">{storage.artifacts.detail || "Artifact storage is unavailable."}</Banner>}
      {unavailable.length > 0 && <Banner tone="bad">
        {unavailable.map(group => `${group.label}: ${group.detail || "this location could not be read."}`).join(" ")}
      </Banner>}
      <DataTable<Artifact>
        label="Runtime, session, service log and backup artifact storage"
        density="compact"
        columns={[
          { key: "label", label: "Area", sortable: true },
          { key: "location", label: "Location", hideBelow: "narrow" },
          { key: "status", label: "State", render: row => <StatePill status={row.status} /> },
          { key: "files", label: "Files", numeric: true, sortable: true, render: row => row.status === "ok" ? row.files.toLocaleString("en-US") : "—" },
          { key: "sizeBytes", label: "Size", numeric: true, sortable: true, render: row => row.status === "ok" ? formatBytes(row.sizeBytes) : "—" },
          { key: "growth", label: "Measured growth", numeric: true, render: row => row.status === "ok" ? formatDelta(row.growth) : "—", sortValue: row => row.growth.deltaBytes ?? 0, sortable: true },
        ]}
        rows={storage.artifacts.groups}
        empty="No artifact measurements are available."
      />
    </Stack>
  </Panel>;
}

function backupItems(storage: StorageHealth): KeyValueItem[] {
  const backups = storage.artifacts.groups.find(group => group.id === "backups");
  if (backups?.status !== "ok") {
    return [{ label: "Backups", value: "Unavailable" }, { label: "Latest backup", value: "Unavailable" }];
  }
  return [
    { label: "Backups", value: `${plural(storage.maintenance.backupCount, "file")} · ${formatBytes(storage.maintenance.backupsBytes)}`, data: true },
    { label: "Latest backup", value: storage.maintenance.lastBackupAt ? <Timestamp value={storage.maintenance.lastBackupAt} /> : "No backup recorded" },
  ];
}

function NeverRead({ health }: { health: Resource<HealthRead> }) {
  if (health.data) return null;
  if (!health.error) return <Skeleton label="Loading service and storage health" variant="card" rows={3} />;
  return <Banner tone="bad" detail={health.error.detail} action={<Button size="sm" onClick={health.refresh}>Retry</Button>}>
    {health.error.message} Backup and cleanup stay available.
  </Banner>;
}

/** Health › Storage: how big the database and the artifacts are, and how fast they grow. */
function StorageTab({ health }: { health: Resource<HealthRead> }) {
  const storage = health.data?.storage;
  if (!storage) return <NeverRead health={health} />;
  const database = storage.database;
  const artifactBytes = storage.artifacts.groups.filter(group => group.status === "ok").reduce((sum, group) => sum + group.sizeBytes, 0);
  return <Stack>
    <Grid min="sm">
      <Stat label="Database" value={database.status === "unavailable" ? "—" : formatBytes(database.sizeBytes)} note={`Growth ${formatDelta(database.growth)}`} />
      <Stat label="Artifacts" value={formatBytes(artifactBytes)} note="Runtime, sessions, service log and backups" />
      <Stat label="Backups" value={storage.artifacts.groups.find(group => group.id === "backups")?.status === "ok" ? String(storage.maintenance.backupCount) : "—"}
        note={storage.maintenance.lastBackupAt ? `Latest ${formatDate(storage.maintenance.lastBackupAt)}` : "No backup recorded"} />
    </Grid>
    <Database storage={storage} />
    <Artifacts storage={storage} />
  </Stack>;
}

/** Health › Maintenance: retention policies, stale worktrees and the derived-history reset. */
function MaintenanceTab({ health, onChanged }: { health: Resource<HealthRead>; onChanged: () => void }) {
  const toast = useToast();
  const trees = useResource<Trees>(treePath, { failure: "Could not read stale worktrees." });
  const [confirm, setConfirm] = useState<"reset" | "clean">();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  async function run(action: "reset" | "clean") {
    setBusy(true);
    setError(undefined);
    try {
      if (action === "reset") {
        await request(root + "/history", { method: "DELETE" }, "Could not reset derived history.");
        toast.show("ok", "Derived history reset. Live gc and beads state was not changed.");
      } else {
        await request(treePath, { method: "DELETE" }, "Could not clean stale worktrees.");
        toast.show("ok", "Stale worktrees cleaned.");
        trees.refresh();
      }
      setConfirm(undefined);
      onChanged();
    } catch (e) {
      setError(problem(e, "The maintenance action failed."));
      // Cleanup removes what it can before it reports a kept worktree.
      if (action === "clean") trees.refresh();
    } finally {
      setBusy(false);
    }
  }
  const storage = health.data?.storage;
  const stale = trees.data?.worktrees ?? [];
  return <Stack>
    <Panel title="Retention">
      {storage ? <KeyValue items={[
        { label: "Derived history", value: storage.maintenance.historyRetention },
        { label: "Growth samples", value: storage.maintenance.sampleRetention },
        { label: "Service log rotation", value: storage.maintenance.logRotation },
        ...backupItems(storage),
      ]} /> : <NeverRead health={health} />}
    </Panel>
    <Panel title="Stale worktrees" actions={stale.length > 0
      ? <Button size="sm" tone="danger" onClick={() => { setError(undefined); setConfirm("clean"); }}>Clean stale worktrees</Button> : undefined}>
      {trees.error && !trees.data
        ? <Banner tone="bad" detail={trees.error.detail} action={<Button size="sm" onClick={trees.refresh}>Retry</Button>}>{trees.error.message}</Banner>
        : <DataTable<Tree & { id: string }> label="Worktrees of closed convoys" density="compact" loading={!trees.data}
          columns={[{ key: "run_id", label: "Run" }, { key: "branch", label: "Branch" }, { key: "path", label: "Checkout" },
            { key: "cleanup", label: "Cleanup", render: tree => tree.kept_reason ? `Kept: ${tree.kept_reason}` : "Removes it" }]}
          rows={stale.map(tree => ({ ...tree, id: tree.path }))} empty="No stale worktrees in this rig." />}
    </Panel>
    <Panel title="Derived history" actions={<Button size="sm" tone="danger" onClick={() => { setError(undefined); setConfirm("reset"); }}>Reset derived history</Button>}>
      <Text variant="muted">Run history, review history and token usage are derived from gc and beads. Resetting clears them here; live state is untouched.</Text>
    </Panel>
    {confirm && <ConfirmDialog open tone="danger" loading={busy}
      title={confirm === "reset" ? "Reset derived history?" : "Clean stale worktrees?"}
      confirmLabel={confirm === "reset" ? "Reset history" : "Clean worktrees"}
      onCancel={() => { if (!busy) setConfirm(undefined); }}
      onConfirm={() => void run(confirm)}>
      <Stack>
        <Text>{confirm === "reset"
          ? "This clears recorded runs, units, reviews and token usage. Paired devices, storage samples, and live gc and beads state are kept."
          : "This removes eligible checkouts and local branches for closed convoys. Worktrees with local changes or unpushed commits stay on the host."}</Text>
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Stack>;
}

interface Check {
  id: string;
  check: string;
  status: string;
  detail: string;
  fix: string;
}

/** The control center's own dependencies, read with Health. */
function ServiceChecks({ health }: { health: Resource<HealthRead> }) {
  const read = health.data;
  if (!read) return <NeverRead health={health} />;
  const checks: Check[] = [
    { id: "gc", check: "Gas City (gc)", status: read.gc.ok ? "ok" : "unavailable",
      detail: read.gc.version ? `gc ${read.gc.version}${read.gc.ok ? "" : ` · ${read.gc.detail ?? ""}`}` : read.gc.detail || "No version reported",
      fix: read.gc.ok ? "—" : "Install or upgrade gc to the version in pack.toml, then run gc bulletfarm preflight." },
    { id: "city", check: "Gas City reads", status: read.city.ok ? "ok" : "unavailable",
      detail: read.city.detail || (read.city.ok ? "The city answered a read" : "Not checked"),
      fix: read.city.ok ? "—" : "Start the city with gc start, check that its controller and bead stores are running, then retry." },
    { id: "running", check: "City and rig running", status: read.halted ? "unavailable" : "ok",
      detail: read.halted?.message ?? "gc status reports no stopped or suspended city or rig",
      fix: read.halted ? `Run ${read.halted.resume}` : "—" },
    { id: "sqlite", check: "SQLite store", status: read.store.ok ? "ok" : "unavailable",
      detail: read.store.detail || "Connection is responding", fix: read.store.ok ? "—" : "Check the database file and restart the control center." },
    { id: "storage", check: "Storage read", status: read.storage.status, detail: read.storage.status === "ok" ? "All measurements read" : "Some measurements are unavailable; see Storage.",
      fix: read.storage.status === "ok" ? "—" : "Open the Storage tab for the area that could not be read." },
    { id: "version", check: "Control center", status: "ok", detail: `Version ${read.version}`, fix: "—" },
  ];
  const failing = checks.filter(check => check.status !== "ok").length;
  return <Stack>
    <DataTable<Check> label="Readiness checks" density="compact" rows={checks} columns={[
      { key: "check", label: "Check" },
      { key: "status", label: "Result", render: row => <StatePill status={row.status} /> },
      { key: "detail", label: "Detail" },
      { key: "fix", label: "Fix", hideBelow: "narrow" },
    ]} />
    <Text variant="small">{failing === 0 ? "Every check passed." : `${failing} ${failing === 1 ? "check needs" : "checks need"} attention.`} Read again with every Health refresh.</Text>
  </Stack>;
}

interface VerbCheck {
  id: string;
  source: string;
  name: string;
  ok: boolean;
  detail: string;
  fix: string;
}

/** What a finished run found, in one sentence for its toast. */
function readinessOutcome(readiness: Readiness): { tone: "ok" | "bad"; message: string } {
  if (readiness.ready) return { tone: "ok", message: "Doctor and preflight passed every check." };
  const failed = readiness.sources.flatMap(source => source.checks.filter(check => !check.ok).map(check => `${source.label.toLowerCase()} ${check.name}`));
  const unavailable = readiness.sources.filter(source => source.state === "unavailable").map(source => source.label);
  const parts: string[] = [];
  if (failed.length > 0) parts.push(`${plural(failed.length, "check")} failed: ${failed.join(", ")}.`);
  if (unavailable.length > 0) parts.push(`${unavailable.join(" and ")} could not run.`);
  return { tone: "bad", message: parts.join(" ") || "The checks did not pass." };
}

function SourceState({ source }: { source: ReadinessSource }) {
  const state = readinessWord(source.state);
  return <Row gap={2}>
    <Pill tone={state.tone}>{state.word}</Pill>
    <Mono>{source.command}</Mono>
    {source.checkedAt && <Text variant="small" as="span">
      {source.state === "running" ? "Last checked " : "Checked "}<Timestamp value={source.checkedAt} />
    </Text>}
  </Row>;
}

/** The one banner over the checks: a run in progress, or a verb that could not run. */
function ReadinessBanner({ readiness }: { readiness: Readiness }) {
  if (readiness.running) {
    const finished = readiness.sources.filter(source => source.state !== "running").length;
    return <Banner tone="wait" meta={readiness.startedAt ? <>Started <Timestamp value={readiness.startedAt} /></> : undefined}>
      Running doctor and preflight: {finished} of {readiness.sources.length} finished. Preflight can take tens of seconds.
    </Banner>;
  }
  const unavailable = readiness.sources.filter(source => source.state === "unavailable");
  if (unavailable.length === 0) return null;
  return <Banner tone="bad" detail={unavailable.map(source => `${source.command}:\n${source.detail ?? ""}`).join("\n\n")}>
    {unavailable.map(source => source.label).join(" and ")} could not run. Check that the city exists and gc can reach it, then run the checks again.
  </Banner>;
}

/** Doctor and preflight, run on demand: this host's tools and logins, and the city's stores, bindings and forge access. */
function VerbChecks() {
  const toast = useToast();
  const [follow, setFollow] = useState(false);
  const readiness = useResource<Readiness>(readinessPath, { failure: "Could not read the readiness checks.", interval: follow ? followInterval : 15_000 });
  const [starting, setStarting] = useState(false);
  const data = readiness.data;
  const running = Boolean(data?.running);
  const wasRunning = useRef(false);
  useEffect(() => {
    setFollow(running);
    if (!data) return;
    if (wasRunning.current && !running) {
      const outcome = readinessOutcome(data);
      toast.show(outcome.tone, outcome.message);
    }
    wasRunning.current = running;
  }, [running, data, toast]);

  async function start() {
    setStarting(true);
    try {
      readiness.setData(await requestJSON<Readiness>(readinessPath, { method: "POST" }, "Could not start the readiness checks."));
    } catch (e) {
      const { message, detail } = problem(e, "Could not start the readiness checks.");
      toast.show("bad", message, { detail });
    } finally {
      setStarting(false);
    }
  }

  const rows: VerbCheck[] = (data?.sources ?? []).flatMap(source => source.checks.map(check => ({
    id: `${source.id}:${check.name}`, source: source.label, name: check.name, ok: check.ok, detail: check.detail, fix: check.fix,
  })));
  return <Panel title="Doctor and preflight" actions={<Button size="sm" loading={starting || running} disabled={!data}
    onClick={() => void start()}>{running ? "Running checks" : "Run checks"}</Button>}>
    <Stack>
      {!data && (readiness.error
        ? <Banner tone="bad" detail={readiness.error.detail} action={<Button size="sm" onClick={readiness.refresh}>Retry</Button>}>{readiness.error.message}</Banner>
        : <Skeleton label="Loading the last readiness checks" rows={2} />)}
      {data && <>
        <ReadinessBanner readiness={data} />
        {!data.checkedAt && !data.running && <Text variant="muted">
          Not run since the control center started. Run checks runs the doctor (tools, harness and forge logins) and preflight (tiers, rig
          binding, bead stores, project profile, worktree base and forge access as gates see it) on this host. The result stays here until the next run.
        </Text>}
        <KeyValue items={data.sources.map(source => ({ label: source.label, value: <SourceState source={source} /> }))} />
        <DataTable<VerbCheck> label="Doctor and preflight checks" density="compact" rows={rows}
          defaultSort={{ key: "ok", direction: "ascending" }}
          empty={data.checkedAt ? "No checks were reported." : "No checks yet."}
          columns={[
            { key: "source", label: "Source", sortable: true },
            { key: "name", label: "Check", sortable: true, render: row => <Mono>{row.name}</Mono> },
            { key: "ok", label: "Result", sortable: true, sortValue: row => row.ok ? 1 : 0, render: row => {
              const word = checkWord(row.ok);
              return <Pill tone={word.tone}>{word.word}</Pill>;
            } },
            { key: "detail", label: "Message", wrap: true },
            { key: "fix", label: "Suggested fix", wrap: true, hideBelow: "narrow", render: row => row.fix || (row.ok ? "—" : "Stated in the message.") },
          ]} />
      </>}
    </Stack>
  </Panel>;
}

/** Health › Readiness: the service's dependencies, and the doctor and preflight checks run on demand. */
function ReadinessTab({ health }: { health: Resource<HealthRead> }) {
  return <Stack>
    <Panel title="Control center">
      <ServiceChecks health={health} />
    </Panel>
    <CityPack onMoved={health.refresh} />
    <VerbChecks />
  </Stack>;
}

/** Health: Storage, Maintenance and Readiness, with Back up database in the header. */
export function Health({ tab = "storage" }: { tab?: HealthTab }) {
  const toast = useToast();
  const health = useResource<HealthRead>(healthPath, { failure: "Health data is unavailable." });
  const fresh = freshnessOf([health], "health could not be read");
  const [backingUp, setBackingUp] = useState(false);
  async function backUp() {
    setBackingUp(true);
    try {
      const backup = await requestJSON<Backup>(root + "/backups", { method: "POST" }, "Could not back up the database.");
      toast.show("ok", `Backup saved: ${backup.filename}.`);
      health.refresh();
    } catch (e) {
      const { message, detail } = problem(e, "Could not back up the database.");
      toast.show("bad", message, { detail });
    } finally {
      setBackingUp(false);
    }
  }
  const read = health.data;
  const failing = read ? [read.gc.ok, read.city.ok, read.store.ok, read.storage.status === "ok", !read.halted, read.readiness?.ready ?? true]
    .filter(ok => !ok).length : 0;
  const tabs: { id: HealthTab; label: string; count?: number }[] = [
    { id: "storage", label: "Storage" },
    { id: "maintenance", label: "Maintenance" },
    { id: "readiness", label: "Readiness", ...(health.data && failing > 0 ? { count: failing } : {}) },
  ];
  const panelId = (id: HealthTab) => `health-${id}-panel`;
  return <Stack gap={5}>
    <PageHeader title="Health" status={health.data ? <StatePill status={health.data.status} /> : undefined}
      freshness={fresh ? <Freshness {...fresh} /> : undefined}
      actions={<Button tone="primary" loading={backingUp} onClick={() => void backUp()}>Back up database</Button>} />
    <Tabs label="Health views" value={tab} items={tabs} panelId={panelId} onChange={next => navigate("health/" + next)} />
    {read?.halted
      ? <Banner tone="bad" detail={read.halted.resume} detailLabel="Resume with">
        {read.halted.message} Runs that wait for Gas City do not advance until it resumes.
      </Banner>
      : read?.readiness && !read.readiness.ready && <Banner tone="bad"
        meta={<>Checked <Timestamp value={read.readiness.checkedAt} /></>}
        action={tab !== "readiness" ? <Button size="sm" href="#/health/readiness">Open Readiness</Button> : undefined}>
        The last doctor and preflight run did not pass. {read.readiness.summary}
      </Banner>}
    <TabPanel id={panelId(tab)}>
      <ErrorBoundary view={healthTabLabels[tab]} resetKey={tab}>
        {tab === "storage" && <StorageTab health={health} />}
        {tab === "maintenance" && <MaintenanceTab health={health} onChanged={health.refresh} />}
        {tab === "readiness" && <ReadinessTab health={health} />}
      </ErrorBoundary>
    </TabPanel>
  </Stack>;
}
