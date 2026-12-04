import { useEffect, useState } from "react";
import type { operations } from "../api/schema";
import { Banner, Button, ConfirmDialog, DataTable, Loader, PageHeader, Panel, Row, Stack } from "../design-system";

type Trees = operations["listStaleWorktrees"]["responses"][200]["content"]["application/json"];
type Backup = operations["backUpDatabase"]["responses"][201]["content"]["application/json"];
type Action = "backup" | "reset" | "clean";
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

export function Maintenance() {
  const [trees, setTrees] = useState<Trees>();
  const [listError, setListError] = useState("");
  const [reload, setReload] = useState(0);
  const [confirm, setConfirm] = useState<"reset" | "clean">();
  const [pending, setPending] = useState<Action>();
  const [result, setResult] = useState<{message: string; failed: boolean}>();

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
        message = "Derived history reset.";
      } else {
        await request(treePath, { method: "DELETE" });
        message = "Worktree cleanup complete.";
      }
      setResult({ message, failed: false });
    } catch (err) {
      setResult({ message: err instanceof Error ? err.message : "Maintenance failed.", failed: true });
    } finally {
      if (action === "clean") setReload(n => n + 1);
      setConfirm(undefined);
      setPending(undefined);
    }
  }

  return <Stack>
    <PageHeader title="MAINTENANCE" />
    {result && <Banner tone={result.failed ? "bad" : "idle"}>{result.message}</Banner>}
    <Panel title="Control center database">
      <Row>
        <Button disabled={Boolean(pending)} onClick={() => void run("backup")}>Back up database</Button>
        <Button tone="danger" disabled={Boolean(pending)} onClick={() => setConfirm("reset")}>Reset derived history</Button>
      </Row>
    </Panel>
    <Panel title="Stale worktrees" actions={<Button size="sm" onClick={() => setReload(n => n + 1)}>Refresh</Button>}>
      <Stack>
        {listError ? <Banner tone="bad">{listError}</Banner> : trees ? <DataTable
          label="Worktrees of closed convoys"
          columns={[{key: "run_id", label: "Run"}, {key: "branch", label: "Branch"}, {key: "path", label: "Checkout"}]}
          rows={trees.worktrees.map(tree => ({...tree, id: tree.path}))}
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
        ? "This clears recorded runs, units, reviews and token usage. Paired devices are kept."
        : "This removes eligible checkouts and local branches for closed convoys. Worktrees with local changes or unpushed commits stay on the host."}
    </ConfirmDialog>}
  </Stack>;
}
