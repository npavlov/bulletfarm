import { AbortRun } from "./AbortRun";
import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, Link, Panel, Row, Stack, TextField } from "../design-system";

type Result = components["schemas"]["ReviewDispatchResult"];

export function ManualReview({ order, onClose }: { order: string; onClose: () => void }) {
  const [change, setChange] = useState("");
  const [force, setForce] = useState(false);
  const [result, setResult] = useState<Result>();
  const [problem, setProblem] = useState("");
  const [busy, setBusy] = useState(false);
  async function submit(dryRun: boolean) {
    setBusy(true);
    setProblem("");
    setResult(undefined);
    try {
      const response = await fetch("/api/v1/reviews/dispatch", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ order, change: change.trim() || undefined, dryRun, force: Boolean(change.trim()) && force }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "The review request failed.");
      setResult(data);
    } catch (err) {
      setProblem(err instanceof Error ? err.message : "Could not request the review.");
    } finally {
      setBusy(false);
    }
  }
  return <Panel title="Review now"><Stack>
    <TextField label="Change number or URL" hint="Leave blank to preview the changes this watch would select." value={change} onChange={setChange} />
    <Checkbox label="Review an already reviewed change" checked={force} disabled={!change.trim()} onChange={setForce} />
    <Row>
      <Button disabled={busy} onClick={() => submit(true)}>Preview</Button>
      <Button tone="primary" disabled={busy || !change.trim()} onClick={() => submit(false)}>Start review</Button>
      <Button disabled={busy} onClick={onClose}>Close</Button>
    </Row>
    {problem && <Banner tone="bad">{problem}</Banner>}
    {result && <Stack>
      <Banner tone="idle">{result.reason || (result.status === "started"
        ? "Review started." : `${result.changes.length} eligible ${result.changes.length === 1 ? "change" : "changes"}.`)}</Banner>
      {result.changes.map((item) => <Stack key={item.number}><Link href={item.url}>#{item.number} {item.title}</Link>
        {result.status === "started" && item.beadId && <AbortRun id={item.beadId} />}
      </Stack>)}
    </Stack>}
  </Stack></Panel>;
}
