import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, ConfirmDialog, Row, Stack, TextField } from "../design-system";

type Gate = components["schemas"]["RunGate"];

export function GateActions({ run, gate, onChange }: {run: string; gate: Gate; onChange: () => void}) {
  const [confirming, setConfirming] = useState(false);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const label = [gate.unit, gate.step, `attempt ${gate.attempt}`].filter(Boolean).join(" · ");
  async function apply(action: "retry" | "skip") {
    if (!gate.controlId || busy) return;
    setBusy(true);
    setError("");
    try {
      const url = `/api/v1/runs/${encodeURIComponent(run)}/gates/${encodeURIComponent(gate.controlId)}/${action}`;
      const r = await fetch(url, action === "skip" ?
        { method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify({reason}) } : {method:"POST"});
      const out = await r.json();
      if (!r.ok) throw new Error(out.message || "Could not update the gate.");
      setMessage(`${label}: ${out.outcome}.`);
      setConfirming(false);
      onChange();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not update the gate.");
      setConfirming(false);
    } finally { setBusy(false); }
  }
  return <Stack>
    {gate.controlId && <Row>
      <Button size="sm" disabled={busy} onClick={()=>void apply("retry")}>Retry {label}</Button>
      <Button size="sm" tone="danger" disabled={busy} onClick={()=>setConfirming(true)}>Skip {label}</Button>
    </Row>}
    {confirming && <ConfirmDialog open tone="danger" title={`Skip ${label}?`} confirmLabel="Record skip" loading={busy}
      onCancel={()=>{if (!busy) setConfirming(false);}} onConfirm={()=>{
        if (reason.trim()) void apply("skip"); else setError("Enter a reason for skipping this verification.");
      }}>
      <Stack>
        <TextField label="Reason for skipping" value={reason} onChange={text=>{setReason(text);setError("");}} />
        <Banner tone="wait">A skipped verification prevents this run from publishing a draft.</Banner>
        {error && <Banner tone="bad">{error}</Banner>}
      </Stack>
    </ConfirmDialog>}
    {gate.operator && <Banner tone="idle">{gate.operatorAction === "skip" ? "Skipped" : "Retried"} by {gate.operator}{gate.operatorReason && ` · ${gate.operatorReason}`}</Banner>}
    {error && !confirming && <Banner tone="bad">{error}</Banner>}
    {message && <Banner tone="idle">{message}</Banner>}
  </Stack>;
}
