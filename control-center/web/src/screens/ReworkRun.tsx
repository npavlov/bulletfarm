import { useState } from "react";
import { Banner, Button, Panel, Stack, TagInput, TextField } from "../design-system";

import { ReviewFeedback } from "./ReviewFeedback";

export function ReworkRun({ run, full, onStarted }: { run: string; full: boolean; onStarted(): void }) {
  const [note, setNote] = useState("");
  const [units, setUnits] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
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
      onStarted();
    } catch (e) {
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
    <Button disabled={busy || !note.trim()} onClick={start}>Reopen run</Button>
  </Stack></Panel>
    <ReviewFeedback key={run} run={run} onStarted={onStarted} />
  </Stack>;
}
