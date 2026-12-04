import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, ConfirmDialog, Stack } from "../design-system";

export function AbortRun({id, enabled = true, onAborted}: {id: string; enabled?: boolean; onAborted?: () => void}) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [result, setResult] = useState<components["schemas"]["AbortResult"]>();
  async function abort() {
    setBusy(true);
    setError("");
    try {
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(id)}/abort`, {method:"POST"});
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || "Could not abort the run.");
      setResult(body);
      onAborted?.();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not abort the run.");
    } finally { setBusy(false); setOpen(false); }
  }
  if (!enabled && !result) return null;
  return <Stack>
    {!result && <Button size="sm" tone="danger" onClick={() => setOpen(true)}>Abort {id}</Button>}
    {open && <ConfirmDialog open tone="danger" loading={busy} title={`Abort ${id}?`} confirmLabel="Abort run"
      onCancel={() => {if (!busy) setOpen(false);}} onConfirm={() => void abort()}>
      This stops assigned agents and the preview. Checkouts with local changes or unarchived commits are retained.
    </ConfirmDialog>}
    {error && <Banner tone="bad">{error}</Banner>}
    {result && <Banner tone="idle">Aborted {result.runId}.{result.retainedWorktrees.length > 0 &&
      ` Retained worktrees: ${result.retainedWorktrees.join(", ")}`}</Banner>}
  </Stack>;
}
