import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, DataTable, Diff, EmptyState, KeyValue, Loader, Mono, Panel, Pill, Stack } from "../design-system";
import { fileStatusWords, humanize } from "./runWords";

type Changes = components["schemas"]["RunChanges"];
type Change = components["schemas"]["RunChange"];

export function RunChanges({ run }: { run: string }) {
  const [result, setResult] = useState<Changes>();
  const [selected, setSelected] = useState<Change>();
  const [error, setError] = useState("");
  const [readingPath, setReadingPath] = useState("");
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    setResult(undefined);
    setSelected(undefined);
    setError("");
    fetch(`/api/v1/runs/${encodeURIComponent(run)}/changes`, { signal: controller.signal })
      .then(async response => {
        const data = await response.json();
        if (!response.ok) throw new Error(data.message || "Could not read changed files.");
        if (!controller.signal.aborted) setResult(data);
      })
      .catch((err: Error) => { if (!controller.signal.aborted) setError(err.message); });
    return () => controller.abort();
  }, [run, revision]);

  async function select(path: string) {
    if (readingPath) return;
    setReadingPath(path);
    setError("");
    try {
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/changes?path=${encodeURIComponent(path)}`);
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "Could not read this patch.");
      setResult(data);
      setSelected(data.selected);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not read this patch.");
    } finally { setReadingPath(""); }
  }

  return <Panel title="Changed files">
    <Stack>
      {error && <Banner tone="bad" action={<Button size="sm" onClick={() => setRevision(value => value + 1)}>Retry</Button>}>{error}</Banner>}
      {!result && !error && <Loader label="Reading changed files" />}
      {result?.state === "worktree_unavailable" && <EmptyState title="Worktree unavailable">The selected run has no verified owned checkout on this host. Its changes cannot be read.</EmptyState>}
      {result?.state === "baseline_unavailable" && <EmptyState title="Baseline unavailable">This legacy run has no recorded immutable implementation baseline. No comparison has been guessed.</EmptyState>}
      {result?.state === "empty" && <EmptyState title="No changes">The owned worktree matches the recorded implementation baseline.</EmptyState>}
      {result && (result.state === "ready" || result.state === "empty") && <KeyValue items={[
        { label: "Base commit", value: <Mono>{result.baseCommit}</Mono>, data: true },
        { label: "Worktree", value: <Mono>{result.worktree}</Mono>, data: true },
      ]} />}
      {result?.state === "ready" && <>
        <DataTable label="Changed files" rows={result.files.map(file => ({ ...file, id: file.path }))} columns={[
          { key: "status", label: "Status", render: file => {
            const status = fileStatusWords[file.status] ?? { word: humanize(file.status), tone: "idle" as const };
            return <Pill tone={status.tone}>{status.word}</Pill>;
          } },
          { key: "path", label: "File", render: file => <Button size="sm" disabled={Boolean(readingPath)} onClick={() => void select(file.path)}>
            {readingPath === file.path ? "Reading…" : file.oldPath ? `${file.oldPath} → ${file.path}` : file.path}
          </Button> },
          { key: "binary", label: "Contents", render: file => file.binary ? "Binary" : "Text" },
        ]} />
        {!selected && <EmptyState title="Select a file">Inspect its patch without leaving this run.</EmptyState>}
        {selected && <Diff path={selected.path} oldPath={selected.oldPath} status={selected.status} binary={selected.binary} patch={selected.patch || ""} />}
      </>}
    </Stack>
  </Panel>;
}
