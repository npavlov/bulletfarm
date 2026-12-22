import { useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { Banner, Button, ConfirmDialog, Stack, Text, useToast } from "../design-system";
import { runPath, runRequest } from "./runApi";

type AbortResult = components["schemas"]["AbortResult"];

/** Confirms and aborts one run. Opened from the run's More menu or the runs list row menu. */
export function AbortRunDialog({ id, title, onClose, onAborted }: {
  id: string;
  /** The run's name as the operator reads it. */
  title: string;
  onClose(): void;
  onAborted?(result: AbortResult): void;
}) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  async function abort() {
    setBusy(true);
    setError(undefined);
    try {
      const result = await runRequest<AbortResult>(runPath(id, "abort"), { method: "POST" });
      const reasons = result.retainedReasons?.length ? ` Reasons: ${result.retainedReasons.join("; ")}.` : "";
      const kept = result.retainedWorktrees?.length ? ` Retained worktrees: ${result.retainedWorktrees.join(", ")}.${reasons}` : "";
      const saved = result.savedBranches?.length ? ` Unfinished work kept on branches: ${result.savedBranches.join(", ")}.` : "";
      const branches = result.keptBranches?.length
        ? ` Kept branches whose checkout is gone and whose commits are not on origin: ${result.keptBranches.join(", ")}.` : "";
      const ended = result.alreadyPublished
        ? `${title} had already published its change. It is finished, not aborted.` : result.abortedRound
        ? `Aborted ${result.abortedRound} of ${title}. The run is finished again at its published revision.` : `Aborted ${title}.`;
      toast.show("ok", `${ended}${saved}${kept}${branches}`);
      onAborted?.(result);
      onClose();
    } catch (err) {
      setError(problem(err, "Could not abort the run."));
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open tone="danger" loading={busy} title="Abort this run?" confirmLabel="Abort run"
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void abort()}>
    <Stack>
      <Text>Abort {title}? Its assigned agents and its preview stop now.</Text>
      <Text variant="muted">Checkouts with local changes or unarchived commits are kept, so the work can be inspected later.
        If the run has a published change, only its current rework or update ends: the run is finished again at the published revision. A run that already published its change is finished, not aborted.</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}

/** A danger button that confirms and aborts one run, for screens outside the run view (budgets, one-off reviews). */
export function AbortRun({ id, title = id, enabled = true, onAborted }: { id: string; title?: string; enabled?: boolean; onAborted?(): void }) {
  const [open, setOpen] = useState(false);
  const [done, setDone] = useState(false);
  if (!enabled || done) return null;
  return <>
    <Button size="sm" tone="danger" onClick={() => setOpen(true)}>Abort {title}…</Button>
    {open && <AbortRunDialog id={id} title={title} onClose={() => setOpen(false)} onAborted={() => { setDone(true); onAborted?.(); }} />}
  </>;
}
