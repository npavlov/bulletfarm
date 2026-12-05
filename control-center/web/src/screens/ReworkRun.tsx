import { useState } from "react";
import { Banner, Button, ConfirmDialog, Panel, Stack, TagInput, TextField } from "../design-system";

import { ReviewFeedback } from "./ReviewFeedback";

export function ReworkRun({ run, full, onStarted }: { run: string; full: boolean; onStarted(): void }) {
  const [note, setNote] = useState("");
  const [units, setUnits] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState("");
  async function start() {
    setBusy(true);
    setError("");
    try {
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/rework`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ note, ...(units.length ? { units } : {}) }),
      });
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || "Could not reopen this run.");
      setConfirming(false);
      onStarted();
    } catch (e) {
      setConfirming(false);
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  return <Stack><Panel title="Rework"><Stack>
    {error && <Banner tone="bad">{error}</Banner>}
    <TextField type="multiline" label="Feedback" value={note} onChange={setNote} required />
    {full && <TagInput label="Design units" hint="Enter unit IDs to rerun, or leave empty for a revised design."
      value={units} onChange={setUnits} data />}
    <Button disabled={busy || !note.trim()} onClick={() => setConfirming(true)}>Reopen run</Button>
  </Stack></Panel>
    {confirming && <ConfirmDialog open title={`Reopen ${run}?`} confirmLabel="Confirm rework" loading={busy}
      onCancel={() => { if (!busy) setConfirming(false); }} onConfirm={() => void start()}>
      The finished run returns to implementation with this feedback. Its recorded draft and worktree history are retained.
    </ConfirmDialog>}
    <ReviewFeedback key={run} run={run} onStarted={onStarted} />
  </Stack>;
}
