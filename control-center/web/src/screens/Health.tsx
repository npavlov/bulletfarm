import { useEffect, useState } from "react";
import type { operations } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, DataTable, Divider, Grid, KeyValue, type KeyValueItem, Loader, PageHeader,
  Panel, Pill, Row, Skeleton, Stack, Stat,
} from "../design-system";

type HealthRead = operations["getHealth"]["responses"][200]["content"]["application/json"];
type StorageHealth = HealthRead["storage"];
type StorageGrowth = StorageHealth["database"]["growth"];
type Artifact = StorageHealth["artifacts"]["groups"][number];
type Trees = operations["listStaleWorktrees"]["responses"][200]["content"]["application/json"];
type Backup = operations["backUpDatabase"]["responses"][201]["content"]["application/json"];
type Action = "backup" | "reset" | "clean";

const healthPath = "/api/v1/health";
const root = "/api/v1/maintenance";
const treePath = root + "/stale-worktrees";

async function request(url: string, init?: RequestInit) {
  const response = await fetch(url, init);
  if (!response.ok) {
    const body = await response.json().catch(() => null);
    throw new Error(body?.message || `Request failed (HTTP ${response.status}).`);
  }
  return response;
}

function formatBytes(value: number): string {
  const units = ["B", "KiB", "MiB", "GiB", "TiB"];
  let scaled = Math.abs(value);
  let unit = 0;
  while (scaled >= 1024 && unit < units.length - 1) {
    scaled /= 1024;
    unit++;
  }
  const digits = unit > 0 && scaled < 10 ? 1 : 0;
  return `${scaled.toFixed(digits)} ${units[unit]}`;
}

function formatDelta(growth: StorageGrowth): string {
  if (!growth.available || growth.deltaBytes === undefined) return "Not available";
  const sign = growth.deltaBytes > 0 ? "+" : growth.deltaBytes < 0 ? "−" : "";
  return sign + formatBytes(growth.deltaBytes);
}

function growthNote(growth: StorageGrowth): string {
  if (!growth.available || !growth.from || !growth.to) return growth.detail;
  return `${growth.samples} samples · ${formatDate(growth.from)} to ${formatDate(growth.to)}`;
}

function formatDate(value: string): string {
  return new Date(value).toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short" });
}

function ReadPill({ status }: { status: "ok" | "degraded" | "unavailable" }) {
  return <Pill tone={status === "ok" ? "ok" : status === "degraded" ? "wait" : "bad"}>{status}</Pill>;
}

function DependencyPill({ ok }: { ok: boolean }) {
  return <Pill tone={ok ? "ok" : "bad"}>{ok ? "ok" : "degraded"}</Pill>;
}

function Database({ storage }: { storage: StorageHealth }) {
  const database = storage.database;
  return <Panel title="Database">
    <Stack>
      {database.status === "unavailable" ? <Banner tone="bad">{database.detail || "Database storage is unavailable."}</Banner> : <>
        {database.status === "degraded" && <Banner tone="wait">{database.detail || "Some database measurements are unavailable."}</Banner>}
        <Grid min="sm">
          <Stat label="Database size" value={formatBytes(database.sizeBytes)} note="Main file and live WAL; backups excluded" />
          <Stat label="Measured growth" value={formatDelta(database.growth)} note={growthNote(database.growth)} />
        </Grid>
        <KeyValue items={[
          { label: "Main database", value: formatBytes(database.mainBytes), data: true },
          { label: "Write-ahead log", value: formatBytes(database.walBytes), data: true },
          { label: "Journal mode", value: database.journalMode || "Unknown", data: true },
          { label: "Schema version", value: database.schemaVersion, data: true },
        ]} />
        <Divider />
        {database.objectsStatus === "unavailable" ? <Banner tone="wait">
          {database.objectsDetail || "This SQLite driver does not provide table and index sizes."}
        </Banner> : <DataTable
          label="SQLite table and index storage"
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

function backupItems(storage: StorageHealth): KeyValueItem[] {
  const backups = storage.artifacts.groups.find(group => group.id === "backups");
  if (backups?.status !== "ok") {
    return [
      { label: "Backups", value: "Unavailable" },
      { label: "Latest backup", value: "Unavailable" },
    ];
  }
  return [
    { label: "Backups", value: `${storage.maintenance.backupCount.toLocaleString("en-US")} files · ${formatBytes(storage.maintenance.backupsBytes)}`, data: true },
    { label: "Latest backup", value: storage.maintenance.lastBackupAt ? formatDate(storage.maintenance.lastBackupAt) : "No backup recorded" },
  ];
}

function Artifacts({ storage }: { storage: StorageHealth }) {
  return <Panel title="Artifacts">
    <Stack>
      {storage.artifacts.status === "unavailable" && <Banner tone="bad">{storage.artifacts.detail || "Artifact storage is unavailable."}</Banner>}
      {storage.artifacts.groups.filter(group => group.status === "unavailable").map(group =>
        <Banner tone="bad" key={group.id}>{group.label}: {group.detail || "This artifact location could not be read."}</Banner>)}
      <DataTable<Artifact>
        label="Runtime, session, service log and backup artifact storage"
        columns={[
          { key: "label", label: "Area", sortable: true },
          { key: "location", label: "Location" },
          { key: "status", label: "State", render: row => <Pill tone={row.status === "ok" ? "ok" : "bad"}>{row.status}</Pill> },
          { key: "files", label: "Files", numeric: true, sortable: true, render: row => row.status === "ok" ? row.files.toLocaleString("en-US") : "—" },
          { key: "sizeBytes", label: "Size", numeric: true, sortable: true, render: row => row.status === "ok" ? formatBytes(row.sizeBytes) : "—" },
          { key: "growth", label: "Measured growth", numeric: true, render: row => row.status === "ok" ? formatDelta(row.growth) : "—", sortValue: row => row.growth.deltaBytes ?? 0, sortable: true },
        ]}
        rows={storage.artifacts.groups}
        empty="No artifact measurements are available."
      />
      <KeyValue items={storage.artifacts.groups.filter(group => group.status === "ok").map(group => ({
        label: `${group.label} growth window`, value: growthNote(group.growth),
      }))} />
    </Stack>
  </Panel>;
}

export function Health() {
  const [health, setHealth] = useState<HealthRead>();
  const [healthError, setHealthError] = useState("");
  const [healthLoading, setHealthLoading] = useState(true);
  const [trees, setTrees] = useState<Trees>();
  const [listError, setListError] = useState("");
  const [reload, setReload] = useState(0);
  const [confirm, setConfirm] = useState<"reset" | "clean">();
  const [pending, setPending] = useState<Action>();
  const [result, setResult] = useState<{ message: string; failed: boolean }>();

  useEffect(() => {
    const controller = new AbortController();
    setHealthLoading(true);
    setHealthError("");
    async function read() {
      const response = await request(healthPath, { signal: controller.signal });
      const data: HealthRead = await response.json();
      if (!controller.signal.aborted) setHealth(data);
    }
    read().catch((err: Error) => { if (!controller.signal.aborted) setHealthError(err.message); })
      .finally(() => { if (!controller.signal.aborted) setHealthLoading(false); });
    return () => controller.abort();
  }, [reload]);

  useEffect(() => {
    const controller = new AbortController();
    setTrees(undefined);
    setListError("");
    async function read() {
      const response = await request(treePath, { signal: controller.signal });
      const data: Trees = await response.json();
      if (!controller.signal.aborted) setTrees(data);
    }
    read().catch((err: Error) => { if (!controller.signal.aborted) setListError(err.message); });
    return () => controller.abort();
  }, [reload]);

  async function run(action: Action) {
    if (pending) return;
    setPending(action);
    setResult(undefined);
    try {
      let message: string;
      if (action === "backup") {
        const response = await request(root + "/backups", { method: "POST" });
        const backup: Backup = await response.json();
        message = `Saved ${backup.filename} in the host database's backups directory.`;
      } else if (action === "reset") {
        await request(root + "/history", { method: "DELETE" });
        message = "Derived history reset. Live gc and beads state was not changed.";
      } else {
        await request(treePath, { method: "DELETE" });
        message = "Worktree cleanup complete.";
      }
      setResult({ message, failed: false });
      setReload(n => n + 1);
    } catch (err) {
      setResult({ message: err instanceof Error ? err.message : "Maintenance action failed.", failed: true });
    } finally {
      setConfirm(undefined);
      setPending(undefined);
    }
  }

  return <Stack>
    <PageHeader title="Health" actions={<Button onClick={() => setReload(n => n + 1)} loading={healthLoading}>Refresh health</Button>} />
    {result && <Banner tone={result.failed ? "bad" : "idle"}>{result.message}</Banner>}
    {healthError && <Banner tone="bad">
      {health ? `Refresh failed: ${healthError} Showing the last successful read from ${formatDate(health.storage.checkedAt)}.` : `Health data is unavailable: ${healthError} Backup and cleanup actions remain available.`}
    </Banner>}
    {health && health.status === "degraded" && !healthError && <Banner tone="wait">
      Some Health reads are degraded. Each unavailable area is named below; no missing measurement is shown as zero growth.
    </Banner>}
    {health ? <>
      <Panel title="Service">
        <KeyValue items={[
          { label: "Control center", value: <ReadPill status={health.status} /> },
          { label: "Version", value: health.version, data: true },
          { label: "Gas City", value: <DependencyPill ok={health.gc.ok} /> },
          { label: "Gas City detail", value: health.gc.version || health.gc.detail || "No additional detail" },
          { label: "SQLite", value: <DependencyPill ok={health.store.ok} /> },
          { label: "SQLite detail", value: health.store.detail || "Connection is responding" },
          { label: "Storage read", value: <ReadPill status={health.storage.status} /> },
          { label: "Checked", value: formatDate(health.storage.checkedAt), data: true },
        ]} />
      </Panel>
      <Database storage={health.storage} />
      <Artifacts storage={health.storage} />
    </> : healthLoading ? <Skeleton label="Loading service and storage health" variant="card" rows={3} /> : <Panel title="Storage">
      <Banner tone="bad">No successful storage read is available. Retry Health to reconnect.</Banner>
    </Panel>}
    <Panel title="Maintenance">
      <Stack>
        <KeyValue items={health ? [
          { label: "Derived history", value: health.storage.maintenance.historyRetention },
          { label: "Growth samples", value: health.storage.maintenance.sampleRetention },
          { label: "Service log rotation", value: health.storage.maintenance.logRotation },
          ...backupItems(health.storage),
        ] : [{ label: "Storage policy", value: healthLoading ? "Waiting for the first Health read." : "Unavailable until the Health read reconnects." }]} />
        <Row>
          <Button tone="primary" disabled={Boolean(pending)} onClick={() => void run("backup")}>Back up database</Button>
          <Button tone="danger" disabled={Boolean(pending)} onClick={() => setConfirm("reset")}>Reset derived history</Button>
        </Row>
      </Stack>
    </Panel>
    <Panel title="Stale worktrees">
      <Stack>
        {listError ? <Banner tone="bad">{listError}</Banner> : trees ? <DataTable
          label="Worktrees of closed convoys"
          columns={[{ key: "run_id", label: "Run" }, { key: "branch", label: "Branch" }, { key: "path", label: "Checkout" }]}
          rows={trees.worktrees.map(tree => ({ ...tree, id: tree.path }))}
          empty="No stale worktrees in this rig."
        /> : <Loader label="Reading worktrees" />}
        {Boolean(trees?.worktrees.length) && <Button tone="danger" disabled={Boolean(pending)} onClick={() => setConfirm("clean")}>Clean stale worktrees</Button>}
      </Stack>
    </Panel>
    {confirm && <ConfirmDialog open tone="danger" loading={Boolean(pending)}
      title={confirm === "reset" ? "Reset derived history?" : "Clean stale worktrees?"}
      confirmLabel={confirm === "reset" ? "Reset history" : "Clean worktrees"}
      onCancel={() => { if (!pending) setConfirm(undefined); }}
      onConfirm={() => void run(confirm)}>
      {confirm === "reset"
        ? "This clears recorded runs, units, reviews and token usage. Paired devices, storage samples, and live gc and beads state are kept."
        : "This removes eligible checkouts and local branches for closed convoys. Worktrees with local changes or unpushed commits stay on the host."}
    </ConfirmDialog>}
  </Stack>;
}
